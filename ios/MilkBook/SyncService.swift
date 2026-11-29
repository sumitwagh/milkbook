import Foundation
import SwiftData
import Security
import Observation
import SwiftUI

/// Syncs MilkBook with the same Supabase tables the MilkBook website uses.
enum SupabaseConfig {
    static let url = "https://fibzdavatlvqdtzwhlhx.supabase.co"
    // Public "anon" key — safe to ship in apps; row-level security keeps each account's data private.
    static let anonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImZpYnpkYXZhdGx2cWR0endobGh4Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTIyMjM4NzIsImV4cCI6MjEwNzc5OTg3Mn0._UIbgsUX-ZoLTbBiPTGf-y0VThX0SpSGcq5F2ALlY5A"
}

struct AuthSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var email: String
}

enum SyncError: LocalizedError {
    case message(String)
    case signedOut

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .signedOut: return "Please sign in again."
        }
    }
}

struct HouseholdInfo: Codable, Equatable {
    var id: String
    var invite_code: String
    var role: String
    var member_count: Int?
    var isOwner: Bool { role == "owner" }
}

struct HouseholdMember: Codable, Identifiable, Equatable {
    var user_id: String
    var email: String?
    var role: String
    var is_me: Bool
    var id: String { user_id }
}

private struct DayRow: Codable {
    var household_id: String?
    var key: String
    var status: String
    var qty: Double
    var price: Double
    var note: String
    var special: Bool
    var updated_at: String?
}

private struct PayRow: Codable {
    var household_id: String?
    var id: String
    var date_key: String
    var amount: Double
    var method: String
    var note: String
}

private struct SettingsRow: Codable {
    var household_id: String?
    var data: WebSettings
    var updated_at: String?
}

@MainActor
@Observable
final class SyncService {
    static let shared = SyncService()

    enum State: Equatable {
        case signedOut, idle, syncing, synced(Date), offline, failed(String)
    }

    var session: AuthSession?
    var state: State = .signedOut
    var household: HouseholdInfo?
    var members: [HouseholdMember] = []
    var isSignedIn: Bool { session != nil }

    private var pendingDays: Set<String> = []
    private var pendingPayments: Set<String> = []
    private var pendingSettings = false
    private var needsInitialMerge = false
    private var running = false
    private var runAgain = false
    private var flushTask: Task<Void, Never>?
    private let defaults = UserDefaults.standard

    init() {
        session = Keychain.load()
        pendingDays = Set(defaults.stringArray(forKey: "sync.pendingDays") ?? [])
        pendingPayments = Set(defaults.stringArray(forKey: "sync.pendingPayments") ?? [])
        pendingSettings = defaults.bool(forKey: "sync.pendingSettings")
        needsInitialMerge = defaults.bool(forKey: "sync.needsInitialMerge")
        if let raw = defaults.data(forKey: "sync.household") {
            household = try? JSONDecoder().decode(HouseholdInfo.self, from: raw)
        }
        state = session == nil ? .signedOut : .idle
    }

    private func saveHousehold() {
        if let h = household, let raw = try? JSONEncoder().encode(h) {
            defaults.set(raw, forKey: "sync.household")
        } else {
            defaults.removeObject(forKey: "sync.household")
        }
    }

    var statusText: String {
        switch state {
        case .signedOut: return "Not signed in"
        case .idle: return "Waiting to sync"
        case .syncing: return "Syncing…"
        case .synced(let d): return "Synced \(d.formatted(date: .omitted, time: .shortened))"
        case .offline: return "Offline — will sync when you’re back online"
        case .failed(let m): return m
        }
    }

    private func persistPending() {
        defaults.set(Array(pendingDays), forKey: "sync.pendingDays")
        defaults.set(Array(pendingPayments), forKey: "sync.pendingPayments")
        defaults.set(pendingSettings, forKey: "sync.pendingSettings")
        defaults.set(needsInitialMerge, forKey: "sync.needsInitialMerge")
    }

    // MARK: - Change hooks (called after every local edit)

    func dayChanged(_ key: String) {
        guard isSignedIn else { return }
        pendingDays.insert(key)
        persistPending()
        scheduleFlush()
    }

    func paymentChanged(_ id: String) {
        guard isSignedIn else { return }
        pendingPayments.insert(id)
        persistPending()
        scheduleFlush()
    }

    func settingsChanged() {
        guard isSignedIn else { return }
        pendingSettings = true
        persistPending()
        scheduleFlush()
    }

    private func scheduleFlush() {
        flushTask?.cancel()
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            await self.sync(pullAfter: false)
        }
    }

    // MARK: - Sync

    func sync(pullAfter: Bool = true) async {
        guard isSignedIn else { return }
        if running { runAgain = true; return }
        running = true
        state = .syncing
        let ctx = DataStore.container.mainContext
        do {
            try await ensureHousehold(ctx)
            if needsInitialMerge { try await initialMerge(ctx) }
            try await push(ctx)
            if pullAfter { try await pull(ctx) }
            state = .synced(Date())
        } catch SyncError.signedOut {
            signOutLocally()
        } catch is URLError {
            state = .offline
        } catch {
            state = .failed(error.localizedDescription)
        }
        running = false
        if runAgain {
            runAgain = false
            await sync(pullAfter: pullAfter)
        }
    }

    private func initialMerge(_ ctx: ModelContext) async throws {
        let remote = try await fetchAll()
        let serverDays = Set(remote.days.map(\.key))
        let serverPays = Set(remote.payments.map(\.id))
        for e in (try? ctx.fetch(FetchDescriptor<DayEntry>())) ?? [] where !serverDays.contains(e.key) {
            pendingDays.insert(e.key)
        }
        for p in (try? ctx.fetch(FetchDescriptor<Payment>())) ?? [] where !serverPays.contains(p.uid) {
            pendingPayments.insert(p.uid)
        }
        if remote.settings == nil { pendingSettings = true }
        needsInitialMerge = false
        persistPending()
    }

    // MARK: - Household

    /// Makes sure we know which household's records to sync; switches records if it changed elsewhere.
    private func ensureHousehold(_ ctx: ModelContext) async throws {
        let info = try JSONDecoder().decode(HouseholdInfo.self, from: try await rpc("milkbook_my_household"))
        if let current = household, current.id != info.id {
            wipeLocal(ctx)
        }
        if household != info {
            household = info
            saveHousehold()
        }
        await refreshMembers()
    }

    /// Replaces this phone's records with the household's (used after joining, leaving or being removed).
    private func wipeLocal(_ ctx: ModelContext) {
        for e in (try? ctx.fetch(FetchDescriptor<DayEntry>())) ?? [] { ctx.delete(e) }
        for p in (try? ctx.fetch(FetchDescriptor<Payment>())) ?? [] { ctx.delete(p) }
        try? ctx.save()
        pendingDays = []
        pendingPayments = []
        pendingSettings = false
        needsInitialMerge = false
        persistPending()
    }

    func refreshMembers() async {
        guard let data = try? await rpc("milkbook_member_list"),
              let list = try? JSONDecoder().decode([HouseholdMember].self, from: data) else { return }
        if list != members { members = list }
    }

    func joinHousehold(code: String) async throws {
        let clean = code.trimmingCharacters(in: .whitespaces).uppercased()
        let data = try await rpc("milkbook_join", ["code": clean])
        let info = try JSONDecoder().decode(HouseholdInfo.self, from: data)
        await switchTo(info)
    }

    func leaveHousehold() async throws {
        let info = try JSONDecoder().decode(HouseholdInfo.self, from: try await rpc("milkbook_leave"))
        await switchTo(info)
    }

    func removeMember(_ id: String) async throws {
        _ = try await rpc("milkbook_remove_member", ["member": id])
        await refreshMembers()
    }

    func newInviteCode() async throws {
        household = try JSONDecoder().decode(HouseholdInfo.self, from: try await rpc("milkbook_new_code"))
        saveHousehold()
    }

    private func switchTo(_ info: HouseholdInfo) async {
        wipeLocal(DataStore.container.mainContext)
        household = info
        saveHousehold()
        await refreshMembers()
        await sync()
    }

    private func rpc(_ name: String, _ args: [String: String] = [:]) async throws -> Data {
        try await rest("POST", "rpc/\(name)", body: try JSONSerialization.data(withJSONObject: args))
    }

    private func push(_ ctx: ModelContext) async throws {
        guard let hh = household?.id else { throw SyncError.message("Couldn’t find your household.") }
        let enc = JSONEncoder()
        let stamp = ISO8601DateFormatter().string(from: Date())
        for key in pendingDays {
            if let e = Actions.fetch(key, ctx) {
                let row = DayRow(household_id: hh, key: key, status: e.status, qty: e.qty, price: e.price,
                                 note: e.note, special: e.special, updated_at: stamp)
                try await rest("POST", "milkbook_days", body: try enc.encode([row]),
                               prefer: "resolution=merge-duplicates,return=minimal")
            } else {
                try await rest("DELETE", "milkbook_days", query: "household_id=eq.\(hh)&key=eq.\(key)")
            }
            pendingDays.remove(key)
            persistPending()
        }
        for id in pendingPayments {
            if let p = fetchPayment(id, ctx) {
                let row = PayRow(household_id: hh, id: p.uid, date_key: p.dateKey, amount: p.amount, method: p.method, note: p.note)
                try await rest("POST", "milkbook_payments", body: try enc.encode([row]),
                               prefer: "resolution=merge-duplicates,return=minimal")
            } else {
                let q = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
                try await rest("DELETE", "milkbook_payments", query: "household_id=eq.\(hh)&id=eq.\(q)")
            }
            pendingPayments.remove(id)
            persistPending()
        }
        if pendingSettings {
            let row = SettingsRow(household_id: hh, data: Self.toWeb(SettingsStore.shared.data), updated_at: stamp)
            try await rest("POST", "milkbook_settings", body: try enc.encode([row]),
                           prefer: "resolution=merge-duplicates,return=minimal")
            pendingSettings = false
            persistPending()
        }
    }

    private func pull(_ ctx: ModelContext) async throws {
        let remote = try await fetchAll()
        var changed = false

        let localDays = (try? ctx.fetch(FetchDescriptor<DayEntry>())) ?? []
        var byKey: [String: DayEntry] = [:]
        for e in localDays { byKey[e.key] = e }
        let remoteKeys = Set(remote.days.map(\.key))
        for r in remote.days where !pendingDays.contains(r.key) {
            if let e = byKey[r.key] {
                if e.status != r.status || e.qty != r.qty || e.price != r.price || e.note != r.note || e.special != r.special {
                    e.status = r.status; e.qty = r.qty; e.price = r.price; e.note = r.note; e.special = r.special
                    e.updatedAt = Date()
                    changed = true
                }
            } else {
                ctx.insert(DayEntry(key: r.key, status: r.status, qty: r.qty, price: r.price, note: r.note, special: r.special))
                changed = true
            }
        }
        for e in localDays where !remoteKeys.contains(e.key) && !pendingDays.contains(e.key) {
            ctx.delete(e)
            changed = true
        }

        let localPays = (try? ctx.fetch(FetchDescriptor<Payment>())) ?? []
        var byId: [String: Payment] = [:]
        for p in localPays { byId[p.uid] = p }
        let remoteIds = Set(remote.payments.map(\.id))
        for r in remote.payments where !pendingPayments.contains(r.id) {
            if let p = byId[r.id] {
                if p.dateKey != r.date_key || p.amount != r.amount || p.method != r.method || p.note != r.note {
                    p.dateKey = r.date_key; p.amount = r.amount; p.method = r.method; p.note = r.note
                    changed = true
                }
            } else {
                ctx.insert(Payment(uid: r.id, dateKey: r.date_key, amount: r.amount, method: r.method, note: r.note))
                changed = true
            }
        }
        for p in localPays where !remoteIds.contains(p.uid) && !pendingPayments.contains(p.uid) {
            ctx.delete(p)
            changed = true
        }
        if changed { try? ctx.save() }

        if !pendingSettings, let w = remote.settings?.data {
            let store = SettingsStore.shared
            var d = store.data
            d.name = w.name ?? d.name
            d.phone = w.phone ?? d.phone
            d.price = w.price ?? d.price
            d.qty = w.qty ?? d.qty
            if let s = w.schedule, !s.isEmpty { d.schedule = s }
            d.autoDeliver = w.autoDeliver ?? d.autoDeliver
            if let sd = w.startDate, YMD(key: sd) != nil { d.startKey = sd }
            d.dueDay = w.dueDay ?? d.dueDay
            if d != store.data {
                let autoChanged = d.autoDeliver != store.data.autoDeliver
                store.data = d
                store.save(sync: false)
                if autoChanged { Reminders.apply(d) }
            }
        }
    }

    private struct Remote {
        var days: [DayRow]
        var payments: [PayRow]
        var settings: SettingsRow?
    }

    private func fetchAll() async throws -> Remote {
        let dec = JSONDecoder()
        let days = try dec.decode([DayRow].self, from: try await rest("GET", "milkbook_days", query: "select=key,status,qty,price,note,special"))
        let pays = try dec.decode([PayRow].self, from: try await rest("GET", "milkbook_payments", query: "select=id,date_key,amount,method,note"))
        let sets = try dec.decode([SettingsRow].self, from: try await rest("GET", "milkbook_settings", query: "select=data"))
        return Remote(days: days, payments: pays, settings: sets.first)
    }

    private func fetchPayment(_ id: String, _ ctx: ModelContext) -> Payment? {
        let k = id
        var fd = FetchDescriptor<Payment>(predicate: #Predicate { $0.uid == k })
        fd.fetchLimit = 1
        return try? ctx.fetch(fd).first
    }

    static func toWeb(_ s: SettingsData) -> WebSettings {
        WebSettings(name: s.name, phone: s.phone, price: s.price, qty: s.qty, schedule: s.schedule,
                    autoDeliver: s.autoDeliver, startDate: s.startKey, dueDay: s.dueDay, v: 2)
    }

    // MARK: - Networking

    @discardableResult
    private func rest(_ method: String, _ table: String, query: String = "", body: Data? = nil,
                      prefer: String? = nil, retried: Bool = false) async throws -> Data {
        let token = try await validToken(forceRefresh: retried)
        guard let url = URL(string: "\(SupabaseConfig.url)/rest/v1/\(table)" + (query.isEmpty ? "" : "?\(query)")) else {
            throw SyncError.message("Bad request.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        req.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 {
            if retried { throw SyncError.signedOut }
            return try await rest(method, table, query: query, body: body, prefer: prefer, retried: true)
        }
        guard (200..<300).contains(code) else {
            throw SyncError.message(Self.errorText(data) ?? "Sync failed (\(code)).")
        }
        return data
    }

    private func validToken(forceRefresh: Bool = false) async throws -> String {
        guard let s = session else { throw SyncError.signedOut }
        if forceRefresh || s.expiresAt.timeIntervalSinceNow < 60 {
            do {
                let data = try await auth("token?grant_type=refresh_token", ["refresh_token": s.refreshToken])
                guard let fresh = Self.parseSession(data) else { throw SyncError.signedOut }
                session = fresh
                Keychain.save(fresh)
                return fresh.accessToken
            } catch is URLError {
                throw URLError(.notConnectedToInternet)
            } catch {
                throw SyncError.signedOut
            }
        }
        return s.accessToken
    }

    private func auth(_ path: String, _ body: [String: String]) async throws -> Data {
        guard let url = URL(string: "\(SupabaseConfig.url)/auth/v1/\(path)") else { throw SyncError.message("Bad request.") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw SyncError.message(Self.errorText(data) ?? "Something went wrong (\(code)).")
        }
        return data
    }

    static func parseSession(_ data: Data) -> AuthSession? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = obj["access_token"] as? String,
              let refresh = obj["refresh_token"] as? String,
              let user = obj["user"] as? [String: Any],
              let id = user["id"] as? String else { return nil }
        let expiresIn = (obj["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return AuthSession(accessToken: access, refreshToken: refresh,
                           expiresAt: Date().addingTimeInterval(expiresIn),
                           userId: id, email: user["email"] as? String ?? "")
    }

    static func errorText(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for k in ["msg", "message", "error_description", "error"] {
            if let s = obj[k] as? String, !s.isEmpty { return s }
        }
        return nil
    }

    // MARK: - Account

    func signIn(email: String, password: String) async throws {
        let data: Data
        do {
            data = try await auth("token?grant_type=password", ["email": email, "password": password])
        } catch SyncError.message(let m) {
            if m.localizedCaseInsensitiveContains("confirm") {
                throw SyncError.message("Please confirm your email first — check your inbox for the link.")
            }
            if m.localizedCaseInsensitiveContains("invalid") {
                throw SyncError.message("Email or password is incorrect.")
            }
            throw SyncError.message(m)
        }
        guard let s = Self.parseSession(data) else { throw SyncError.message("Couldn’t sign in. Try again.") }
        start(s)
    }

    /// Returns true when signed in straight away, false when the email needs confirming first.
    func signUp(email: String, password: String) async throws -> Bool {
        let data = try await auth("signup", ["email": email, "password": password])
        if let s = Self.parseSession(data) {
            start(s)
            return true
        }
        return false
    }

    private func start(_ s: AuthSession) {
        session = s
        Keychain.save(s)
        needsInitialMerge = true
        persistPending()
        state = .idle
        Task { await sync() }
    }

    func signOut() {
        if let token = session?.accessToken, let url = URL(string: "\(SupabaseConfig.url)/auth/v1/logout") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: req).resume()
        }
        signOutLocally()
    }

    private func signOutLocally() {
        session = nil
        household = nil
        members = []
        saveHousehold()
        Keychain.delete()
        pendingDays = []
        pendingPayments = []
        pendingSettings = false
        needsInitialMerge = false
        persistPending()
        state = .signedOut
    }
}

// MARK: - Keychain

enum Keychain {
    private static let service = "com.sumitwagh.MilkBook.session"
    private static let account = "session"

    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func save(_ s: AuthSession) {
        guard let data = try? JSONEncoder().encode(s) else { return }
        delete()
        var q = base
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    static func load() -> AuthSession? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(AuthSession.self, from: data)
    }

    static func delete() {
        SecItemDelete(base as CFDictionary)
    }
}

// MARK: - Sign-in screen

struct AuthSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncService.self) private var sync
    @State private var creating = false
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var info: String?
    @FocusState private var focus: Field?

    private enum Field { case email, password }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                    SecureField("Password", text: $password)
                        .textContentType(creating ? .newPassword : .password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { Task { await submit() } }
                } header: {
                    Text(creating ? "Create your account" : "Sign in")
                } footer: {
                    Text("Use the same account as the MilkBook website. Your deliveries and payments then stay in sync on both.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(Color.missRed) }
                }
                if let info {
                    Section { Text(info).foregroundStyle(Color.okGreen) }
                }
                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView() } else { Text(creating ? "Create account" : "Sign in").fontWeight(.semibold) }
                            Spacer()
                        }
                    }
                    .disabled(busy)
                    Button(creating ? "I already have an account" : "New here? Create an account") {
                        creating.toggle()
                        error = nil
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Sync")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { focus = .email }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func submit() async {
        focus = nil
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), e.contains(".") else { error = "Enter a valid email address."; return }
        guard password.count >= 6 else { error = "Password must be at least 6 characters."; return }
        busy = true
        error = nil
        info = nil
        do {
            if creating {
                let signedIn = try await sync.signUp(email: e, password: password)
                if signedIn {
                    dismiss()
                } else {
                    creating = false
                    info = "Account created. Open the confirmation link we emailed you, then sign in here."
                }
            } else {
                try await sync.signIn(email: e, password: password)
                dismiss()
            }
        } catch is URLError {
            error = "No internet connection."
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

// MARK: - Household screen section

struct HouseholdSection: View {
    @Environment(SyncService.self) private var sync
    @Environment(Toaster.self) private var toaster
    @State private var code = ""
    @State private var busy = false
    @State private var confirmJoin = false
    @State private var confirmLeave = false
    @State private var removing: HouseholdMember?
    @FocusState private var codeFocused: Bool

    private var inviteText: String {
        "Join our MilkBook household: open https://milkbook-tau.vercel.app or the MilkBook iPhone app, sign in with your email, go to Settings → Household and enter code \(sync.household?.invite_code ?? "")"
    }

    var body: some View {
        Section {
            ForEach(sync.members) { m in
                HStack(spacing: 10) {
                    Text(String((m.email ?? "?").prefix(1)).uppercased())
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(m.role == "owner" ? Color.brand : Color.okGreen)
                        .frame(width: 30, height: 30)
                        .background((m.role == "owner" ? Color.brand : Color.okGreen).opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.email ?? "Member").font(.subheadline).lineLimit(1)
                        Text(m.role == "owner" ? "Owner" : "Member").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if m.is_me {
                        Text("You").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    } else if sync.household?.isOwner == true {
                        Button("Remove", role: .destructive) { removing = m }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
            }

            if let h = sync.household {
                if h.isOwner {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Invite code").font(.caption).foregroundStyle(.secondary)
                            Text(h.invite_code)
                                .font(.title3.weight(.bold).monospaced())
                                .tracking(3)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        ShareLink(item: inviteText) {
                            Label("Invite", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                    }
                    Button("Make a new invite code") {
                        Task { await run { try await sync.newInviteCode() } success: { "New invite code ready" } }
                    }
                    .font(.subheadline)
                    if sync.members.count <= 1 {
                        HStack {
                            TextField("Join with a code", text: $code)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .focused($codeFocused)
                                .submitLabel(.join)
                                .onSubmit { askJoin() }
                                .onChange(of: code) { code = String(code.uppercased().prefix(6)) }
                            Button("Join") { askJoin() }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.borderless)
                                .disabled(code.count != 6 || busy)
                        }
                    }
                } else {
                    Button("Leave household", role: .destructive) { confirmLeave = true }
                }
            }
        } header: {
            Text("Household")
        } footer: {
            Text(sync.household?.isOwner == true
                 ? "Share MilkBook with family. They sign in with their own email and enter your code; everyone then sees and edits the same records."
                 : "You’re sharing this household’s records with everyone in it.")
        }
        .task { await sync.refreshMembers() }
        .confirmationDialog("Join this household?", isPresented: $confirmJoin, titleVisibility: .visible) {
            Button("Join") {
                let c = code
                Task { await run { try await sync.joinHousehold(code: c) } success: { "You joined the household" }; code = "" }
            }
        } message: {
            Text("Your current MilkBook records will be replaced with the shared household’s records.")
        }
        .confirmationDialog("Leave this household?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) {
                Task { await run { try await sync.leaveHousehold() } success: { "You left the household" } }
            }
        } message: {
            Text("You’ll stop seeing the shared records and start with an empty MilkBook of your own.")
        }
        .confirmationDialog("Remove \(removing?.email ?? "this member")?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let m = removing {
                    Task { await run { try await sync.removeMember(m.user_id) } success: { "Member removed" } }
                }
                removing = nil
            }
        } message: {
            Text("They will no longer see or change your records.")
        }
    }

    private func askJoin() {
        codeFocused = false
        guard code.count == 6 else { toaster.show("Enter the 6-character code you were given."); return }
        confirmJoin = true
    }

    private func run(_ work: () async throws -> Void, success: () -> String) async {
        busy = true
        do {
            try await work()
            toaster.show(success())
        } catch is URLError {
            toaster.show("No internet connection.")
        } catch {
            toaster.show(error.localizedDescription)
        }
        busy = false
    }
}
