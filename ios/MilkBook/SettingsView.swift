import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(Toaster.self) private var toaster
    @Environment(\.modelContext) private var ctx
    @State private var share: ShareItem?
    @State private var importing = false
    @State private var pendingRestore: BackupFile?
    @State private var confirmErase = false
    @State private var showAuth = false
    @State private var confirmSignOut = false
    @State private var priceText = ""
    @FocusState private var focus: Field?

    private enum Field { case name, phone, price }
    @Environment(SyncService.self) private var sync

    private let weekdays = ["S", "M", "T", "W", "T", "F", "S"]
    private let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    if let s = sync.session {
                        LabeledContent("Account", value: s.email)
                        HStack {
                            Label(sync.statusText, systemImage: syncIcon)
                                .font(.footnote)
                                .foregroundStyle(syncColor)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            Button("Sync now") { Task { await sync.sync(full: true) } }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.borderless)
                                .disabled(sync.state == .syncing)
                        }
                        Button("Sign out", role: .destructive) { confirmSignOut = true }
                    } else {
                        Button {
                            showAuth = true
                        } label: {
                            Label("Sign in to sync with the website", systemImage: "arrow.triangle.2.circlepath")
                                .fontWeight(.semibold)
                        }
                    }
                } header: {
                    Text("Sync")
                } footer: {
                    Text(sync.isSignedIn
                         ? "Changes sync with the MilkBook website and any other device signed in to this account."
                         : "Sign in with the same account as the MilkBook website to keep both in sync.")
                }

                if sync.isSignedIn {
                    HouseholdSection()
                }

                Section("Milkman") {
                    TextField("Name, e.g. Ramesh Dairy", text: $store.data.name)
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        .focused($focus, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focus = .phone }
                    HStack {
                        TextField("Contact number", text: $store.data.phone)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .focused($focus, equals: .phone)
                        if let url = phoneURL {
                            Link(destination: url) {
                                Image(systemName: "phone.fill")
                                    .font(.footnote)
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                                    .background(Color.okGreen, in: Circle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Call milkman")
                        }
                    }
                }

                Section {
                    HStack {
                        Text("Price per litre")
                        Spacer()
                        Text("₹").foregroundStyle(.secondary)
                        TextField("60", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focus, equals: .price)
                            .frame(maxWidth: 90)
                            .onChange(of: priceText) {
                                if let v = Double(priceText.replacingOccurrences(of: ",", with: ".")), v >= 0, v < 100_000 {
                                    store.data.price = round2(v)
                                }
                            }
                    }
                    Stepper(value: $store.data.qty, in: 0.25...20, step: 0.25) {
                        HStack {
                            Text("Usual daily quantity")
                            Spacer()
                            Text(litres(store.data.qty)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Currency", value: "Indian Rupee (₹)")
                } header: {
                    Text("Milk & price")
                } footer: {
                    Text("Price changes apply to new entries only — past records keep the price they were saved with.")
                }

                Section {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { i in
                            let on = store.data.schedule.contains(i)
                            Button {
                                toggleDay(i)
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
                } footer: {
                    Text("Other days show as “Off” and are never counted or billed.")
                }

                Section {
                    Toggle(isOn: $store.data.autoDeliver) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Count every delivery day automatically")
                            Text(store.data.autoDeliver
                                 ? "You only mark the days milk didn’t come."
                                 : "Only days you mark as delivered are billed.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Billing cycle", value: "Monthly")
                    Picker("Payment due on", selection: $store.data.dueDay) {
                        ForEach(1...28, id: \.self) { Text("\($0) of next month").tag($0) }
                    }
                    DatePicker("Tracking started on", selection: startDate, displayedComponents: .date)
                } header: {
                    Text("Billing")
                } footer: {
                    Text("Days before the start date aren’t tracked or billed.")
                }

                Section {
                    Toggle("Daily reminder", isOn: $store.data.reminderOn)
                    if store.data.reminderOn {
                        DatePicker("Time", selection: reminderTime, displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text("Reminder")
                } footer: {
                    Text("A daily notification. Press and hold it to tap “Milk not delivered” without opening the app. You can also say “Milk not delivered in MilkBook” to Siri.")
                }

                Section {
                    Button { if let u = Backup.export(ctx, settings: store.data) { share = ShareItem(url: u) } } label: {
                        Label("Export backup", systemImage: "square.and.arrow.up")
                    }
                    Button { importing = true } label: {
                        Label("Restore from backup", systemImage: "square.and.arrow.down")
                    }
                    Button(role: .destructive) { confirmErase = true } label: {
                        Label("Erase all data", systemImage: "trash")
                    }
                } header: {
                    Text("Your data")
                } footer: {
                    Text("Records are saved on this iPhone\(sync.isSignedIn ? " and synced to your account" : ""). Backups use the same file format as the MilkBook web app, so you can move records between them.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { priceText = plain(store.data.price) }
            .onDisappear { focus = nil }
            .onChange(of: focus) { old, _ in
                // Tidy the price field when leaving it (empty or invalid text goes back to the saved price).
                if old == .price { priceText = plain(store.data.price) }
            }
            .onChange(of: store.data.price) {
                if focus != .price { priceText = plain(store.data.price) }
            }
            .onChange(of: store.data) { old, new in
                store.save()
                if old.reminderOn != new.reminderOn || old.reminderMinutes != new.reminderMinutes || old.autoDeliver != new.autoDeliver {
                    Reminders.apply(new)
                }
            }
            .sheet(item: $share) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
            .sheet(isPresented: $showAuth) { AuthSheet() }
            .confirmationDialog("Sign out of sync?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button(sync.pendingCount > 0 ? "Sign out anyway" : "Sign out", role: .destructive) { sync.signOut() }
            } message: {
                Text(sync.pendingCount > 0
                     ? "\(sync.pendingCount) change\(sync.pendingCount == 1 ? "" : "s") on this device haven’t synced yet and will be lost. Connect to the internet first to keep them."
                     : "Your records stay safe in your account and are removed from this device. Sign in again to see them.")
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    do { pendingRestore = try Backup.read(url) } catch { toaster.show("That file isn’t a MilkBook backup.") }
                case .failure:
                    toaster.show("Couldn’t open that file.")
                }
            }
            .confirmationDialog("Restore this backup?", isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }), titleVisibility: .visible) {
                Button("Replace my records", role: .destructive) {
                    if let f = pendingRestore { Backup.restore(f, ctx, store: store); toaster.show("Backup restored") }
                    pendingRestore = nil
                }
                Button("Cancel", role: .cancel) { pendingRestore = nil }
            } message: {
                Text("Your current deliveries, payments and settings will be replaced with the ones in the backup.")
            }
            .confirmationDialog("Erase all MilkBook data?", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Erase everything", role: .destructive) {
                    Backup.eraseAll(ctx)
                    store.data = SettingsData.fresh()
                    store.save()
                    Reminders.apply(store.data)
                    toaster.show("All data erased")
                }
            } message: {
                Text("Every delivery, payment and setting will be permanently deleted. Export a backup first if you might need it.")
            }
        }
    }

    private var syncIcon: String {
        switch sync.state {
        case .synced: return "checkmark.icloud"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .offline: return "icloud.slash"
        case .failed: return "exclamationmark.icloud"
        default: return "icloud"
        }
    }

    private var syncColor: Color {
        switch sync.state {
        case .synced: return .okGreen
        case .offline, .failed: return .missRed
        default: return .secondary
        }
    }

    private var phoneURL: URL? {
        let digits = store.data.phone.filter { $0.isNumber || $0 == "+" }
        guard digits.count >= 6 else { return nil }
        return URL(string: "tel:\(digits)")
    }

    private var startDate: Binding<Date> {
        Binding(
            get: { YMD(key: store.data.startKey)?.date ?? Date() },
            set: { store.data.startKey = YMD(date: $0).key }
        )
    }

    private var reminderTime: Binding<Date> {
        Binding(
            get: {
                let m = store.data.reminderMinutes
                return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
            },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                store.data.reminderMinutes = (c.hour ?? 20) * 60 + (c.minute ?? 0)
            }
        )
    }

    private func plain(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    private func toggleDay(_ i: Int) {
        focus = nil
        var s = store.data.schedule
        if let idx = s.firstIndex(of: i) {
            guard s.count > 1 else { toaster.show("Keep at least one delivery day."); return }
            s.remove(at: idx)
        } else {
            s.append(i)
            s.sort()
        }
        store.data.schedule = s
    }
}
