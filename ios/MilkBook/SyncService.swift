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

private struct DayRow: Codable {
    var user_id: String?
    var key: String
    var status: String
    var qty: Double
    var price: Double
    var note: String
    var special: Bool
    var updated_at: String?
}

private struct PayRow: Codable {
    var user_id: String?
    var id: String
    var date_key: String
    var amount: Double
    var method: String
    var note: String
}

private struct SettingsRow: Codable {
    var user_id: String?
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
        state = session == nil ? .signedOut : .idle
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

    private func push(_ ctx: ModelContext) async throws {
        guard let uid = session?.userId else { throw SyncError.signedOut }
        let enc = JSONEncoder()
        let stamp = ISO8601DateFormatter().string(from: Date())
        for key in pendingDays {
            if let e = Actions.fetch(key, ctx) {
                let row = DayRow(user_id: uid, key: key, status: e.status, qty: e.qty, price: e.price,
                                 note: e.note, special: e.special, updated_at: stamp)
                try await rest("POST", "milkbook_days", body: try enc.encode([row]),
                               prefer: "resolution=merge-duplicates,return=minimal")
            } else {
                try await rest("DELETE", "milkbook_days", query: "key=eq.\(key)")
            }
            pendingDays.remove(key)
            persistPending()
        }
        for id in pendingPayments {
            if let p = fetchPayment(id, ctx) {
                let row = PayRow(user_id: uid, id: p.uid, date_key: p.dateKey, amount: p.amount, method: p.method, note: p.note)
                try await rest("POST", "milkbook_payments", body: try enc.encode([row]),
                               prefer: "resolution=merge-duplicates,return=minimal")
            } else {
                let q = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
                try await rest("DELETE", "milkbook_payments", query: "id=eq.\(q)")
            }
            pendingPayments.remove(id)
            persistPending()
        }
        if pendingSettings {
            let row = SettingsRow(user_id: uid, data: Self.toWeb(SettingsStore.shared.data), updated_at: stamp)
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
