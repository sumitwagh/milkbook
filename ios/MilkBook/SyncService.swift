import Foundation
import SwiftData
import Security
import Observation
import SwiftUI
import Network

enum AppConfig {
    static let website = "https://milkbook-tau.vercel.app"
    static let webRedirect = "https%3A%2F%2Fmilkbook-tau.vercel.app%2F"
    static let privacyURL = URL(string: "\(website)/privacy")!
    static let termsURL = URL(string: "\(website)/terms")!
    static let supportURL = URL(string: "\(website)/support")!
    static let supportEmail = "hello@sumitwagh.com"
    /// Turn on after enrolling in the Apple Developer Program: add the "Sign in with Apple" capability in Xcode
    /// and enable the Apple provider in Supabase (Authentication → Providers → Apple, Client ID = bundle ID).
    static let appleSignIn = false
    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}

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

// Rows returned by milkbook_sync
private struct RDay: Decodable {
    let key: String
    let status: String
    let qty: Double
    let price: Double
    let note: String
    let special: Bool
    let deleted: Bool
    let version: Int
}

private struct RPay: Decodable {
    let id: String
    let date_key: String
    let amount: Double
    let method: String
    let note: String
    let deleted: Bool
    let version: Int
}

private struct RSettings: Decodable {
    let data: WebSettings
    let version: Int
}

private struct SyncResponse: Decodable {
    let household_id: String
    let days: [RDay]
    let payments: [RPay]
    let settings: RSettings?
    let cursor: Int64
    let conflicts: Int
}

/// Keeps this device in step with the household's records on the server.
///
/// How it stays correct:
/// - Every local change is queued with the time it was made (`pending…`), and survives app restarts and being offline.
/// - Each change is sent with the server version it was based on (`base…`). If another device changed the same
///   record in between, the server keeps whichever edit was made most recently and logs the other one.
/// - Deletions are sent as tombstones, so other devices delete too and nothing comes back by accident.
/// - Pulls are incremental (`cursor`); a full pull on launch heals anything missed.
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
    /// Shown as a toast by the app when the server resolved a conflict.
    var notice: String?
    var noticeSeq = 0
    var conflictsResolved = 0
    @ObservationIgnored private var loggedErrors = Set<String>()
    var lastSynced: Date?
    var isSignedIn: Bool { session != nil }
    var pendingCount: Int { pendingDays.count + pendingPayments.count + (pendingSettings > 0 ? 1 : 0) }

    private var pendingDays: [String: Double] = [:]      // date key -> edit time
    private var pendingPayments: [String: Double] = [:]  // payment id -> edit time
    private var pendingSettings: Double = 0
    private var baseDays: [String: Int] = [:]            // server version this device last saw
    private var basePays: [String: Int] = [:]
    private var baseSettings: Int?
    private var cursor: Int64 = 0
    private var needsInitialMerge = false
    private var running = false
    private var runAgain = false
    private var retryCount = 0
    private var flushTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private let defaults = UserDefaults.standard
    private let realtime = RealtimeClient()
    private let monitor = NWPathMonitor()
    private(set) var isOnline = true

    init() {
        session = Keychain.load()
        pendingDays = (defaults.dictionary(forKey: "sync.v2.pendingDays") as? [String: Double]) ?? [:]
        pendingPayments = (defaults.dictionary(forKey: "sync.v2.pendingPayments") as? [String: Double]) ?? [:]
        pendingSettings = defaults.double(forKey: "sync.v2.pendingSettings")
        baseDays = (defaults.dictionary(forKey: "sync.v2.baseDays") as? [String: Int]) ?? [:]
        basePays = (defaults.dictionary(forKey: "sync.v2.basePays") as? [String: Int]) ?? [:]
        baseSettings = defaults.object(forKey: "sync.v2.baseSettings") as? Int
        needsInitialMerge = defaults.bool(forKey: "sync.needsInitialMerge")
        // Changes queued by the previous version of the app.
        let now = Date().timeIntervalSince1970
        for k in defaults.stringArray(forKey: "sync.pendingDays") ?? [] where pendingDays[k] == nil { pendingDays[k] = now }
        for k in defaults.stringArray(forKey: "sync.pendingPayments") ?? [] where pendingPayments[k] == nil { pendingPayments[k] = now }
        if defaults.bool(forKey: "sync.pendingSettings") && pendingSettings == 0 { pendingSettings = now }
        defaults.removeObject(forKey: "sync.pendingDays")
        defaults.removeObject(forKey: "sync.pendingPayments")
        defaults.removeObject(forKey: "sync.pendingSettings")
        if let raw = defaults.data(forKey: "sync.household") {
            household = try? JSONDecoder().decode(HouseholdInfo.self, from: raw)
        }
        if let t = defaults.object(forKey: "sync.lastSynced") as? Date { lastSynced = t }
        state = session == nil ? .signedOut : .idle
        persist()

        realtime.onChange = { [weak self] in
            Task { @MainActor in self?.scheduleFlush(delay: 300, pull: true) }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let cameBack = online && !self.isOnline
                self.isOnline = online
                if cameBack {
                    self.retryCount = 0
                    await self.sync()
                } else if !online, self.isSignedIn {
                    self.state = .offline
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "milkbook.network"))
    }

    var statusText: String {
        switch state {
        case .signedOut: return "Not signed in"
        case .idle: return pendingCount > 0 ? "\(pendingCount) change\(pendingCount == 1 ? "" : "s") waiting" : "Waiting to sync"
        case .syncing: return "Syncing…"
        case .synced: return pendingCount > 0 ? "\(pendingCount) change\(pendingCount == 1 ? "" : "s") waiting" : "Synced"
        case .offline: return pendingCount > 0 ? "Offline · \(pendingCount) waiting" : "Offline"
        case .failed: return "Sync failed"
        }
    }

    var detailText: String {
        switch state {
        case .offline: return "You’re offline. Changes are saved on this device and sync automatically when you’re back online."
        case .failed(let m): return "Last sync failed: \(m). MilkBook keeps retrying."
        case .syncing: return "Sending and receiving changes…"
        default: return pendingCount > 0 ? "Changes are waiting to sync." : "Everything is up to date."
        }
    }

    private func saveHousehold() {
        if let h = household, let raw = try? JSONEncoder().encode(h) {
            defaults.set(raw, forKey: "sync.household")
        } else {
            defaults.removeObject(forKey: "sync.household")
        }
    }

    private func persist() {
        defaults.set(pendingDays, forKey: "sync.v2.pendingDays")
        defaults.set(pendingPayments, forKey: "sync.v2.pendingPayments")
        defaults.set(pendingSettings, forKey: "sync.v2.pendingSettings")
        defaults.set(baseDays, forKey: "sync.v2.baseDays")
        defaults.set(basePays, forKey: "sync.v2.basePays")
        if let b = baseSettings { defaults.set(b, forKey: "sync.v2.baseSettings") } else { defaults.removeObject(forKey: "sync.v2.baseSettings") }
        defaults.set(needsInitialMerge, forKey: "sync.needsInitialMerge")
        defaults.set(lastSynced, forKey: "sync.lastSynced")
    }

    // MARK: - Change hooks (called after every local edit)

    func dayChanged(_ key: String) {
        guard isSignedIn else { return }
        pendingDays[key] = Date().timeIntervalSince1970
        persist()
        scheduleFlush()
    }

    func paymentChanged(_ id: String) {
        guard isSignedIn else { return }
        pendingPayments[id] = Date().timeIntervalSince1970
        persist()
        scheduleFlush()
    }

    func settingsChanged() {
        guard isSignedIn else { return }
        pendingSettings = Date().timeIntervalSince1970
        persist()
        scheduleFlush()
    }

    private func scheduleFlush(delay: Int = 600, pull: Bool = false) {
        flushTask?.cancel()
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, let self else { return }
            await self.sync()
        }
    }

    // MARK: - Sync

    /// Sends queued changes and receives everything that changed elsewhere, in one request.
    func sync(full: Bool = false) async {
        guard isSignedIn else { return }
        if running { runAgain = true; return }
        running = true
        retryTask?.cancel()
        state = .syncing
        let ctx = DataStore.container.mainContext
        if full { cursor = 0 }
        do {
            try await ensureHousehold(ctx)
            if needsInitialMerge { initialMerge(ctx) }
            try await exchange(ctx)
            retryCount = 0
            lastSynced = Date()
            persist()
            state = .synced(Date())
            if let hh = household?.id, let token = session?.accessToken { realtime.connect(token: token, household: hh) }
        } catch SyncError.signedOut {
            signOutLocally(clearData: false)
        } catch is URLError {
            state = .offline
            scheduleRetry()
        } catch {
            state = .failed(error.localizedDescription)
            logError("sync: \(error.localizedDescription)")
            scheduleRetry()
        }
        running = false
        if runAgain {
            runAgain = false
            await sync()
        }
    }

    private func scheduleRetry() {
        retryCount += 1
        let wait = min(60.0, 2.0 * pow(2.0, Double(min(retryCount, 5))))
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    /// First sign-in on this device: offer everything already on the phone to the account.
    /// Records the server already has a newer edit for keep the server's version.
    private func initialMerge(_ ctx: ModelContext) {
        for e in (try? ctx.fetch(FetchDescriptor<DayEntry>())) ?? [] where pendingDays[e.key] == nil {
            pendingDays[e.key] = e.updatedAt.timeIntervalSince1970
        }
        for p in (try? ctx.fetch(FetchDescriptor<Payment>())) ?? [] where pendingPayments[p.uid] == nil {
            pendingPayments[p.uid] = p.createdAt.timeIntervalSince1970
        }
        if pendingSettings == 0 { pendingSettings = 1 } // oldest possible edit: an existing household's settings win
        needsInitialMerge = false
        persist()
    }

    private func exchange(_ ctx: ModelContext) async throws {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp: (Double) -> String = { iso.string(from: Date(timeIntervalSince1970: $0)) }
        let sentDays = pendingDays, sentPays = pendingPayments, sentSettings = pendingSettings
        let wasFull = cursor == 0

        var days: [[String: Any]] = []
        for (key, t) in sentDays {
            var c: [String: Any] = ["key": key, "edited_at": stamp(t), "base_version": baseDays[key] as Any? ?? NSNull()]
            if let e = Actions.fetch(key, ctx) {
                c["status"] = e.status; c["qty"] = e.qty; c["price"] = e.price
                c["note"] = e.note; c["special"] = e.special; c["deleted"] = false
            } else {
                c["deleted"] = true
            }
            days.append(c)
        }
        var pays: [[String: Any]] = []
        for (id, t) in sentPays {
            var c: [String: Any] = ["id": id, "edited_at": stamp(t), "base_version": basePays[id] as Any? ?? NSNull()]
            if let p = fetchPayment(id, ctx) {
                c["date_key"] = p.dateKey; c["amount"] = p.amount; c["method"] = p.method; c["note"] = p.note; c["deleted"] = false
            } else {
                c["deleted"] = true
            }
            pays.append(c)
        }
        var changes: [String: Any] = ["days": days, "payments": pays]
        if sentSettings > 0 {
            let web = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.toWeb(SettingsStore.shared.data)))
            changes["settings"] = ["data": web, "edited_at": stamp(sentSettings), "base_version": baseSettings as Any? ?? NSNull()]
        }
        let body = try JSONSerialization.data(withJSONObject: ["changes": changes, "since": cursor])
        let data = try await rest("POST", "rpc/milkbook_sync", body: body)
        let res = try JSONDecoder().decode(SyncResponse.self, from: data)
        guard res.household_id == household?.id else {
            runAgain = true   // household changed elsewhere; the next pass notices and switches over
            return
        }

        // Confirmed: forget changes that weren't edited again while this request was in flight.
        for (k, t) in sentDays where pendingDays[k] == t { pendingDays[k] = nil }
        for (k, t) in sentPays where pendingPayments[k] == t { pendingPayments[k] = nil }
        if sentSettings > 0 && pendingSettings == sentSettings { pendingSettings = 0 }

        apply(res, full: wasFull, ctx)
        cursor = res.cursor
        if res.conflicts > 0 {
            conflictsResolved += res.conflicts
            notice = res.conflicts == 1
                ? "Another device changed the same entry. The most recent edit was kept."
                : "\(res.conflicts) entries were also changed on another device. The most recent edits were kept."
            noticeSeq += 1
            cursor = 0          // fetch the winning values
            runAgain = true
        }
        persist()
    }

    private func apply(_ res: SyncResponse, full: Bool, _ ctx: ModelContext) {
        var changed = false
        let localDays = (try? ctx.fetch(FetchDescriptor<DayEntry>())) ?? []
        var byKey: [String: DayEntry] = [:]
        for e in localDays { byKey[e.key] = e }

        if full {
            let seen = Set(res.days.map(\.key))
            for k in baseDays.keys where !seen.contains(k) { baseDays[k] = nil }
        }
        for r in res.days {
            if !full, let v = baseDays[r.key], v > r.version { continue }
            baseDays[r.key] = r.version
            guard pendingDays[r.key] == nil else { continue }   // this device's newer change goes out next
            if r.deleted {
                if let e = byKey[r.key] { ctx.delete(e); byKey[r.key] = nil; changed = true }
            } else if let e = byKey[r.key] {
                if e.status != r.status || e.qty != r.qty || e.price != r.price || e.note != r.note || e.special != r.special {
                    e.status = r.status; e.qty = r.qty; e.price = r.price; e.note = r.note; e.special = r.special
                    changed = true
                }
            } else {
                let e = DayEntry(key: r.key, status: r.status, qty: r.qty, price: r.price, note: r.note, special: r.special)
                ctx.insert(e); byKey[r.key] = e; changed = true
            }
        }
        if full {
            for (k, e) in byKey where baseDays[k] == nil && pendingDays[k] == nil { ctx.delete(e); changed = true }
        }

        let localPays = (try? ctx.fetch(FetchDescriptor<Payment>())) ?? []
        var byId: [String: Payment] = [:]
        for p in localPays { byId[p.uid] = p }
        if full {
            let seen = Set(res.payments.map(\.id))
            for k in basePays.keys where !seen.contains(k) { basePays[k] = nil }
        }
        for r in res.payments {
            if !full, let v = basePays[r.id], v > r.version { continue }
            basePays[r.id] = r.version
            guard pendingPayments[r.id] == nil else { continue }
            if r.deleted {
                if let p = byId[r.id] { ctx.delete(p); byId[r.id] = nil; changed = true }
            } else if let p = byId[r.id] {
                if p.dateKey != r.date_key || p.amount != r.amount || p.method != r.method || p.note != r.note {
                    p.dateKey = r.date_key; p.amount = r.amount; p.method = r.method; p.note = r.note
                    changed = true
                }
            } else {
                let p = Payment(uid: r.id, dateKey: r.date_key, amount: r.amount, method: r.method, note: r.note)
                ctx.insert(p); byId[r.id] = p; changed = true
            }
        }
        if full {
            for (k, p) in byId where basePays[k] == nil && pendingPayments[k] == nil { ctx.delete(p); changed = true }
        }
        if changed { try? ctx.save() }

        if let s = res.settings {
            if full || (baseSettings ?? 0) <= s.version {
                baseSettings = s.version
                if pendingSettings == 0 { applySettings(s.data) }
            }
        } else if full {
            baseSettings = nil
        }
    }

    private func applySettings(_ w: WebSettings) {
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
        d.currency = w.currency ?? d.currency
        d.rates = w.rates ?? []
        d.normalizeRates()
        if d != store.data {
            let autoChanged = d.autoDeliver != store.data.autoDeliver
            store.data = d
            store.save(sync: false)
            if autoChanged { Reminders.apply(d) }
        }
    }

    // MARK: - Household

    /// Makes sure we know which household's records to sync; switches records if it changed elsewhere.
    private func ensureHousehold(_ ctx: ModelContext) async throws {
        let info = try JSONDecoder().decode(HouseholdInfo.self, from: try await rpc("milkbook_my_household"))
        if let current = household, current.id != info.id {
            resetLocal(ctx)
        }
        if household != info {
            household = info
            saveHousehold()
        }
        if members.isEmpty || members.count != (info.member_count ?? members.count) { await refreshMembers() }
    }

    /// Clears this device's copy of the records and sync bookkeeping (after switching household or signing out).
    private func resetLocal(_ ctx: ModelContext) {
        for e in (try? ctx.fetch(FetchDescriptor<DayEntry>())) ?? [] { ctx.delete(e) }
        for p in (try? ctx.fetch(FetchDescriptor<Payment>())) ?? [] { ctx.delete(p) }
        try? ctx.save()
        pendingDays = [:]
        pendingPayments = [:]
        pendingSettings = 0
        baseDays = [:]
        basePays = [:]
        baseSettings = nil
        cursor = 0
        needsInitialMerge = false
        persist()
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

    // MARK: - Account management

    /// Emails a password-reset link. The link opens the MilkBook website, where the new password is set.
    func requestPasswordReset(email: String) async throws {
        _ = try await auth("recover?redirect_to=\(AppConfig.webRedirect)", ["email": email])
    }

    func changePassword(_ newPassword: String) async throws {
        _ = try await updateUser(["password": newPassword], query: "")
    }

    /// Sends a confirmation link to the new address; the email changes once it is opened.
    func changeEmail(_ newEmail: String) async throws {
        _ = try await updateUser(["email": newEmail], query: "?redirect_to=\(AppConfig.webRedirect)")
    }

    /// Permanently deletes this account (App Store guideline 5.1.1(v)).
    /// The server hands a shared household to the remaining members, or deletes it if this was the only member.
    func deleteAccount() async throws {
        _ = try await rpc("milkbook_delete_account")
        signOutLocally(clearData: true)
        pendingDays = [:]
        pendingPayments = [:]
        pendingSettings = 0
        persist()
    }

    /// Sign in with Apple: exchanges Apple's identity token for a MilkBook session.
    func signInWithApple(idToken: String, nonce: String) async throws {
        let data = try await auth("token?grant_type=id_token", ["provider": "apple", "id_token": idToken, "nonce": nonce])
        guard let s = Self.parseSession(data) else { throw SyncError.message("Couldn’t sign in with Apple. Try again.") }
        start(s)
    }

    private func updateUser(_ body: [String: String], query: String) async throws -> Data {
        let token = try await validToken()
        guard let url = URL(string: "\(SupabaseConfig.url)/auth/v1/user\(query)") else { throw SyncError.message("Bad request.") }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.timeoutInterval = 20
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let m = Self.errorText(data) ?? "Something went wrong (\(code))."
            if m.localizedCaseInsensitiveContains("different from the old") { throw SyncError.message("Choose a password you haven’t used before.") }
            if m.localizedCaseInsensitiveContains("weak") || m.localizedCaseInsensitiveContains("pwned") {
                throw SyncError.message("That password is too easy to guess — try a longer one.")
            }
            throw SyncError.message(m)
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let em = obj["email"] as? String,
           var s = session, s.email != em {
            s.email = em; session = s; Keychain.save(s)
        }
        return data
    }

    /// Reports a sync failure (message, app version and platform only — never record contents). Max once per message per launch.
    func logError(_ message: String) {
        guard isSignedIn, !loggedErrors.contains(message) else { return }
        loggedErrors.insert(message)
        Task { _ = try? await rpc("milkbook_log_error", ["platform": "ios", "app_version": AppConfig.version, "message": String(message.prefix(500))]) }
    }

    func newInviteCode() async throws {
        household = try JSONDecoder().decode(HouseholdInfo.self, from: try await rpc("milkbook_new_code"))
        saveHousehold()
    }

    private func switchTo(_ info: HouseholdInfo) async {
        realtime.disconnect()
        resetLocal(DataStore.container.mainContext)
        household = info
        saveHousehold()
        await refreshMembers()
        await sync(full: true)
    }

    private func rpc(_ name: String, _ args: [String: String] = [:]) async throws -> Data {
        try await rest("POST", "rpc/\(name)", body: try JSONSerialization.data(withJSONObject: args))
    }

    private func fetchPayment(_ id: String, _ ctx: ModelContext) -> Payment? {
        let k = id
        var fd = FetchDescriptor<Payment>(predicate: #Predicate { $0.uid == k })
        fd.fetchLimit = 1
        return try? ctx.fetch(fd).first
    }

    static func toWeb(_ s: SettingsData) -> WebSettings {
        WebSettings(name: s.name, phone: s.phone, price: s.price, qty: s.qty, schedule: s.schedule,
                    autoDeliver: s.autoDeliver, startDate: s.startKey, dueDay: s.dueDay,
                    currency: s.currency, rates: s.rates, v: 2)
    }

    // MARK: - App lifecycle

    func appBecameActive() {
        guard isSignedIn else { return }
        Task { await sync(full: true) }
    }

    func appWentToBackground() {
        realtime.disconnect()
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
        let data = try await auth("signup?redirect_to=\(AppConfig.webRedirect)", ["email": email, "password": password])
        if let s = Self.parseSession(data) {
            start(s)
            return true
        }
        return false
    }

    private func start(_ s: AuthSession) {
        session = s
        Keychain.save(s)
        cursor = 0
        needsInitialMerge = true
        persist()
        state = .idle
        Task { await sync(full: true) }
    }

    /// Signs out. This device's copy of the records is cleared (they stay safe in the account),
    /// so the next person to sign in on it never sees them.
    func signOut() {
        if let token = session?.accessToken, let url = URL(string: "\(SupabaseConfig.url)/auth/v1/logout") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: req).resume()
        }
        signOutLocally(clearData: true)
    }

    private func signOutLocally(clearData: Bool) {
        realtime.disconnect()
        if clearData { resetLocal(DataStore.container.mainContext) }
        session = nil
        household = nil
        members = []
        saveHousehold()
        Keychain.delete()
        if !clearData {
            // Session expired: keep queued changes so nothing is lost; they go out after signing in again.
            needsInitialMerge = true
        }
        persist()
        state = .signedOut
    }
}

// MARK: - Live updates (Supabase Realtime over a WebSocket)

/// Listens for changes to the household's records and pokes the sync engine, so edits made on the
/// website or another phone appear within a second. Polling and foreground syncs remain as a fallback.
@MainActor
final class RealtimeClient {
    var onChange: (() -> Void)?
    private var task: URLSessionWebSocketTask?
    private var heartbeat: Task<Void, Never>?
    private var reconnect: Task<Void, Never>?
    private var household: String?
    private var token: String?
    private var ref = 0
    private var attempts = 0

    func connect(token: String, household: String) {
        if self.household == household, task != nil {
            if self.token != token { self.token = token; sendToken() }
            return
        }
        disconnect()
        self.household = household
        self.token = token
        let base = SupabaseConfig.url.replacingOccurrences(of: "https://", with: "wss://")
        guard let url = URL(string: "\(base)/realtime/v1/websocket?apikey=\(SupabaseConfig.anonKey)&vsn=1.0.0") else { return }
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        t.resume()
        let filter = "household_id=eq.\(household)"
        let tables = ["milkbook_days", "milkbook_payments", "milkbook_settings"]
        let payload: [String: Any] = [
            "config": [
                "broadcast": ["self": false],
                "presence": ["key": ""],
                "postgres_changes": tables.map { ["event": "*", "schema": "public", "table": $0, "filter": filter] }
            ],
            "access_token": token
        ]
        send(["topic": topic, "event": "phx_join", "payload": payload, "ref": nextRef(), "join_ref": "1"])
        listen(t)
        heartbeat = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                guard let self, !Task.isCancelled else { return }
                self.send(["topic": "phoenix", "event": "heartbeat", "payload": [String: Any](), "ref": self.nextRef()])
            }
        }
    }

    func disconnect() {
        heartbeat?.cancel(); heartbeat = nil
        reconnect?.cancel(); reconnect = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        household = nil
    }

    private var topic: String { "realtime:milkbook-\(household ?? "")" }

    private func nextRef() -> String { ref += 1; return String(ref) }

    private func sendToken() {
        guard let token else { return }
        send(["topic": topic, "event": "access_token", "payload": ["access_token": token], "ref": nextRef()])
    }

    private func send(_ obj: [String: Any]) {
        guard let task, let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    private func listen(_ t: URLSessionWebSocketTask) {
        Task { @MainActor [weak self] in
            while true {
                do {
                    let msg = try await t.receive()
                    guard let self, self.task === t else { return }
                    self.attempts = 0
                    var text: String?
                    switch msg {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: break
                    }
                    if let text, let data = text.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       obj["event"] as? String == "postgres_changes" {
                        self.onChange?()
                    }
                } catch {
                    guard let self, self.task === t, let hh = self.household, let token = self.token else { return }
                    // Connection dropped: try again with backoff.
                    self.task = nil
                    self.heartbeat?.cancel()
                    self.household = nil
                    self.attempts += 1
                    let wait = min(30.0, pow(2.0, Double(min(self.attempts, 5))))
                    self.reconnect = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(wait))
                        guard !Task.isCancelled else { return }
                        self?.connect(token: token, household: hh)
                    }
                    return
                }
            }
        }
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
                if AppConfig.appleSignIn {
                    Section {
                        AppleSignInButton(onError: { error = $0 }, onSuccess: { dismiss() })
                            .listRowInsets(EdgeInsets())
                    } footer: {
                        Text("Or use your email below.")
                    }
                }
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
                    if creating {
                        Text("At least 8 characters.").font(.caption).foregroundStyle(.secondary)
                    }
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
                    if !creating {
                        Button("Forgot password?") { Task { await resetPassword() } }
                            .frame(maxWidth: .infinity)
                            .disabled(busy)
                    }
                    Button(creating ? "I already have an account" : "New here? Create an account") {
                        creating.toggle()
                        error = nil
                    }
                    .frame(maxWidth: .infinity)
                } footer: {
                    Text(LocalizedStringKey(creating
                         ? "By creating an account you agree to the [Terms of Use](\(AppConfig.termsURL.absoluteString)) and [Privacy Policy](\(AppConfig.privacyURL.absoluteString))."
                         : "[Privacy Policy](\(AppConfig.privacyURL.absoluteString)) · [Terms of Use](\(AppConfig.termsURL.absoluteString))"))
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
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

    private func resetPassword() async {
        focus = nil
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), e.contains(".") else { error = "Enter your email above, then tap “Forgot password?”."; focus = .email; return }
        busy = true; error = nil; info = nil
        do {
            try await sync.requestPasswordReset(email: e)
            info = "If that email has an account, we’ve sent a link to set a new password."
        } catch is URLError {
            error = "No internet connection."
        } catch {
            let m = error.localizedDescription
            self.error = m.localizedCaseInsensitiveContains("second") ? "Please wait a minute before asking for another link." : m
        }
        busy = false
    }

    private func submit() async {
        focus = nil
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), e.contains(".") else { error = "Enter a valid email address."; return }
        guard password.count >= (creating ? 8 : 6) else {
            error = creating ? "Use at least 8 characters." : "Password must be at least 6 characters."; return
        }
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
