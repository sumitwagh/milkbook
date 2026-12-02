import SwiftUI
import SwiftData
import AuthenticationServices
import CryptoKit

// MARK: - Account section (Settings)

struct AccountSection: View {
    @Environment(SyncService.self) private var sync
    @State private var sheet: Sheet?
    @State private var confirmSignOut = false

    private enum Sheet: String, Identifiable { case email, password, delete; var id: String { rawValue } }

    var body: some View {
        Section {
            if let s = sync.session {
                LabeledContent("Email", value: s.email)
                Button("Change email") { sheet = .email }
                Button("Change password") { sheet = .password }
                Button("Sign out") { confirmSignOut = true }
                Button("Delete account", role: .destructive) { sheet = .delete }
            }
        } header: {
            Text("Account")
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .email: ChangeEmailSheet()
            case .password: ChangePasswordSheet()
            case .delete: DeleteAccountSheet()
            }
        }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(sync.pendingCount > 0 ? "Sign out anyway" : "Sign out", role: .destructive) { sync.signOut() }
        } message: {
            Text(sync.pendingCount > 0
                 ? "\(sync.pendingCount) change\(sync.pendingCount == 1 ? "" : "s") on this device haven’t synced yet and will be lost. Connect to the internet first to keep them."
                 : "Your records stay safe in your account and are removed from this device. Sign in again to see them.")
        }
    }
}

struct ChangePasswordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncService.self) private var sync
    @Environment(Toaster.self) private var toaster
    @State private var pw = ""
    @State private var pw2 = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("New password", text: $pw).textContentType(.newPassword)
                    SecureField("Type it again", text: $pw2).textContentType(.newPassword)
                } footer: {
                    Text("At least 8 characters.")
                }
                if let error { Section { Text(error).foregroundStyle(Color.missRed) } }
            }
            .navigationTitle("Change password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button("Save") { Task { await save() } }.fontWeight(.semibold) }
                }
            }
        }
    }

    private func save() async {
        guard pw.count >= 8 else { error = "Use at least 8 characters."; return }
        guard pw == pw2 else { error = "The passwords don’t match."; return }
        busy = true; error = nil
        do {
            try await sync.changePassword(pw)
            toaster.show("Password updated")
            dismiss()
        } catch is URLError {
            error = "No internet connection."
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

struct ChangeEmailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncService.self) private var sync
    @Environment(Toaster.self) private var toaster
    @State private var email = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("New email", text: $email)
                        .keyboardType(.emailAddress).textContentType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: {
                    Text("We’ll send a confirmation link to the new address. Your email changes once you open it.")
                }
                if let error { Section { Text(error).foregroundStyle(Color.missRed) } }
            }
            .navigationTitle("Change email")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button("Send link") { Task { await save() } }.fontWeight(.semibold) }
                }
            }
        }
    }

    private func save() async {
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), e.contains(".") else { error = "Enter a valid email address."; return }
        busy = true; error = nil
        do {
            try await sync.changeEmail(e)
            toaster.show("Check \(e) for a confirmation link")
            dismiss()
        } catch is URLError {
            error = "No internet connection."
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

struct DeleteAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncService.self) private var sync
    @Environment(SettingsStore.self) private var store
    @Environment(Toaster.self) private var toaster
    @State private var confirm = ""
    @State private var busy = false
    @State private var error: String?

    private var shared: Bool { sync.members.contains { !$0.is_me } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(shared
                         ? "Your login will be deleted. The shared household records stay with the other members of your household."
                         : "Your login and all your MilkBook records — deliveries, payments and settings — will be permanently deleted.")
                    Text("This can’t be undone. To keep a copy, export a backup from Settings first.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    TextField("Type DELETE to confirm", text: $confirm)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                }
                if let error { Section { Text(error).foregroundStyle(Color.missRed) } }
                Section {
                    Button(role: .destructive) {
                        Task { await delete() }
                    } label: {
                        HStack { Spacer(); if busy { ProgressView() } else { Text("Delete my account").fontWeight(.semibold) }; Spacer() }
                    }
                    .disabled(busy || confirm.trimmingCharacters(in: .whitespaces).uppercased() != "DELETE")
                }
            }
            .navigationTitle("Delete account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func delete() async {
        busy = true; error = nil
        do {
            try await sync.deleteAccount()
            store.data = SettingsData.fresh()
            store.data.currency = Money.guessCurrency()
            store.save(sync: false)
            Reminders.apply(store.data)
            toaster.show("Your account has been deleted")
            dismiss()
        } catch is URLError {
            error = "No internet connection. Your account was not deleted."
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

// MARK: - About & legal

struct AboutSection: View {
    var body: some View {
        Section {
            Link(destination: AppConfig.supportURL) { Label("Help & support", systemImage: "questionmark.circle") }
            Link(destination: URL(string: "mailto:\(AppConfig.supportEmail)?subject=MilkBook%20\(AppConfig.version.replacingOccurrences(of: " ", with: "%20"))")!) {
                Label("Email us", systemImage: "envelope")
            }
            Link(destination: AppConfig.privacyURL) { Label("Privacy Policy", systemImage: "hand.raised") }
            Link(destination: AppConfig.termsURL) { Label("Terms of Use", systemImage: "doc.text") }
            LabeledContent("Version", value: AppConfig.version)
        } header: {
            Text("About")
        } footer: {
            Text("MilkBook doesn’t show ads or track you. Made in Pune.")
        }
    }
}

// MARK: - Price, quantity & delivery days (with start date)

struct RateEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var store
    @Environment(Toaster.self) private var toaster
    @State private var priceText = ""
    @State private var qty: Double = 1
    @State private var schedule: [Int] = []
    @State private var from = Date()
    @State private var allPast = false
    @State private var error: String?

    private let weekdays = ["S", "M", "T", "W", "T", "F", "S"]
    private let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    private var hasHistory: Bool {
        guard let st = YMD(key: store.data.startKey) else { return true }
        return st < YMD.today
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Milk & price") {
                    HStack {
                        Text("Price per litre")
                        Spacer()
                        Text(Money.symbol()).foregroundStyle(.secondary)
                        TextField("60", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 100)
                    }
                    Stepper(value: $qty, in: 0.25...20, step: 0.25) {
                        HStack { Text("Litres a day"); Spacer(); Text(litres(qty)).monospacedDigit().foregroundStyle(.secondary) }
                    }
                }
                Section {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { i in
                            let on = schedule.contains(i)
                            Button {
                                if on { if schedule.count > 1 { schedule.removeAll { $0 == i } } } else { schedule.append(i); schedule.sort() }
                            } label: {
                                Text(weekdays[i])
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .foregroundStyle(on ? Color.white : Color.secondary)
                                    .background(on ? Color.brand : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(weekdayNames[i])
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Delivery days")
                }
                if hasHistory {
                    Section {
                        DatePicker("Starts from", selection: $from, displayedComponents: .date)
                            .disabled(allPast)
                        Toggle("Apply to every past day too", isOn: $allPast)
                    } header: {
                        Text("When does this change start?")
                    } footer: {
                        Text(allPast
                             ? "Only to fix a mistake: all past bills will be recalculated with these values."
                             : "Days before this date keep the old price, quantity and days, so earlier bills stay the same.")
                    }
                }
                if let error { Section { Text(error).foregroundStyle(Color.missRed) } }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .navigationTitle("Price & delivery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.fontWeight(.semibold) }
            }
            .onAppear {
                let d = store.data
                priceText = d.price.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
                qty = d.qty
                schedule = d.schedule.sorted()
            }
        }
    }

    private func save() {
        guard let p = Double(priceText.replacingOccurrences(of: ",", with: ".")), p >= 0, p < 100_000 else {
            error = "Enter a valid price per litre."; return
        }
        var d = store.data
        let unchanged = abs(d.price - p) < 0.001 && abs(d.qty - qty) < 0.001 && d.schedule.sorted() == schedule
        guard !unchanged else { dismiss(); return }
        d.applyRate(price: round2(p), qty: qty, schedule: schedule, from: (hasHistory && !allPast) ? YMD(date: from) : nil)
        store.data = d
        store.save()
        toaster.show("Saved")
        dismiss()
    }
}

// MARK: - Away for a few days

struct AwaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(SettingsStore.self) private var store
    @Environment(Toaster.self) private var toaster
    @Query private var entries: [DayEntry]
    @Query private var payments: [Payment]
    @State private var start = Date()
    @State private var end = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var note = "I was out of town"
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("From", selection: $start, displayedComponents: .date)
                    DatePicker("To", selection: $end, in: start..., displayedComponents: .date)
                    TextField("Note", text: $note)
                } footer: {
                    Text("Every delivery day in this range is marked not delivered, so it isn’t billed. Use it for holidays or when the milkman is on leave.")
                }
                if let error { Section { Text(error).foregroundStyle(Color.missRed) } }
            }
            .navigationTitle("Away for a few days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Mark days") { save() }.fontWeight(.semibold) }
            }
        }
    }

    private func save() {
        let a = YMD(date: min(start, end)), b = YMD(date: max(start, end))
        guard let span = Calendar.current.dateComponents([.day], from: a.date, to: b.date).day, span <= 92 else {
            error = "Pick a range of up to three months."; return
        }
        let book = Book(entries: entries, payments: payments, settings: store.data)
        var changed: [(YMD, EntrySnap?)] = []
        let text = String(note.trimmingCharacters(in: .whitespaces).prefix(120))
        for i in 0...span {
            guard let date = Calendar.current.date(byAdding: .day, value: i, to: a.date) else { continue }
            let ymd = YMD(date: date)
            let info = book.info(ymd)
            guard info.scheduled, info.status != .untracked else { continue }
            let before = Actions.snapshot(ymd, ctx)
            Actions.set(ymd, EntrySnap(status: "n", qty: 0, price: 0, note: text.isEmpty ? (before?.note ?? "") : text, special: false), ctx)
            changed.append((ymd, before))
        }
        dismiss()
        guard !changed.isEmpty else { toaster.show("No delivery days in that range."); return }
        Actions.haptic()
        toaster.show("\(changed.count) day\(changed.count == 1 ? "" : "s") marked not delivered") {
            for (ymd, snap) in changed { Actions.restore(ymd, snap, ctx) }
        }
    }
}

// MARK: - First-run welcome

struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var store
    @AppStorage("milkbook.onboarded") private var onboarded = false
    @State private var name = ""
    @State private var priceText = ""
    @State private var qty: Double = 1
    @State private var currency = "INR"
    @State private var showAuth = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "drop.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(Color.brand, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        Text("Welcome to MilkBook").font(.title2.bold())
                        Text("Every delivery day counts automatically. You only tap the days milk didn’t come, and your monthly bill works itself out.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                Section("Your milkman") {
                    TextField("Name, e.g. Ramesh Dairy", text: $name).textInputAutocapitalization(.words)
                    HStack {
                        Text("Price per litre")
                        Spacer()
                        Text(Money.symbol(currency)).foregroundStyle(.secondary)
                        TextField("60", text: $priceText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                    }
                    Stepper(value: $qty, in: 0.25...20, step: 0.25) {
                        HStack { Text("Litres a day"); Spacer(); Text(litres(qty)).monospacedDigit().foregroundStyle(.secondary) }
                    }
                    Picker("Currency", selection: $currency) {
                        ForEach(Money.choices, id: \.self) { c in Text("\(Money.name(c)) (\(Money.symbol(c)))").tag(c) }
                    }
                }
                Section {
                    Button { finish() } label: {
                        HStack { Spacer(); Text("Start tracking").fontWeight(.semibold); Spacer() }
                    }
                    Button("I already use MilkBook — sign in") { showAuth = true }
                        .frame(maxWidth: .infinity)
                } footer: {
                    Text("No account needed — records stay on this iPhone. Sign in any time to sync with the website and your family.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .interactiveDismissDisabled()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Skip") { onboarded = true; dismiss() } } }
            .onAppear {
                let d = store.data
                priceText = d.price.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
                qty = d.qty
                currency = d.currency
            }
            .sheet(isPresented: $showAuth, onDismiss: {
                if SyncService.shared.isSignedIn { onboarded = true; dismiss() }
            }) { AuthSheet() }
        }
    }

    private func finish() {
        var d = store.data
        d.name = String(name.trimmingCharacters(in: .whitespaces).prefix(60))
        if let p = Double(priceText.replacingOccurrences(of: ",", with: ".")), p >= 0, p < 100_000 { d.price = round2(p) }
        d.qty = qty
        d.currency = currency
        d.rates = []
        store.data = d
        store.save()
        onboarded = true
        dismiss()
    }
}

// MARK: - Sign in with Apple (enabled by AppConfig.appleSignIn)

struct AppleSignInButton: View {
    @Environment(SyncService.self) private var sync
    @Environment(\.colorScheme) private var scheme
    var onError: (String) -> Void
    var onSuccess: () -> Void
    @State private var nonce = ""

    var body: some View {
        SignInWithAppleButton(.continue) { req in
            nonce = Self.randomNonce()
            req.requestedScopes = [.email]
            req.nonce = Self.sha256(nonce)
        } onCompletion: { result in
            switch result {
            case .success(let auth):
                guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                      let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
                    onError("Couldn’t sign in with Apple. Try again."); return
                }
                Task {
                    do { try await sync.signInWithApple(idToken: token, nonce: nonce); onSuccess() }
                    catch { onError(error.localizedDescription) }
                }
            case .failure(let e):
                if (e as? ASAuthorizationError)?.code != .canceled { onError("Couldn’t sign in with Apple. Try again.") }
            }
        }
        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
        .frame(height: 48)
    }

    static func randomNonce(_ length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var gen = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars[Int(gen.next() % UInt64(chars.count))] })
    }

    static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
