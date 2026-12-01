import SwiftUI

extension Color {
    static let brand = Color(red: 0.114, green: 0.357, blue: 0.839)
    static let brandDeep = Color(red: 0.082, green: 0.275, blue: 0.659)
    static let okGreen = Color(red: 0.09, green: 0.60, blue: 0.33)
    static let missRed = Color(red: 0.84, green: 0.23, blue: 0.23)
    static let pendAmber = Color(red: 0.85, green: 0.58, blue: 0.02)
    static let specialBlue = Color(red: 0.15, green: 0.42, blue: 0.95)
}

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }

    /// Adds a "Done" button above the keyboard. Use once per navigation stack that has text fields.
    func keyboardDoneButton() -> some View { modifier(KeyboardDone()) }

    /// Keeps content at a comfortable reading width on iPad and Mac, centred.
    func readableWidth(_ max: CGFloat = 720) -> some View {
        frame(maxWidth: max).frame(maxWidth: .infinity)
    }
}

/// Dismisses the keyboard from anywhere.
@MainActor
func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct KeyboardDone: ViewModifier {
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { hideKeyboard() }
                    .fontWeight(.semibold)
            }
        }
    }
}

enum Layout {
    static let screenPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 12
}

struct ChipStyle: ButtonStyle {
    var on: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(minHeight: 32)
            .background(on ? Color.brand : Color(.tertiarySystemFill), in: Capsule())
            .foregroundStyle(on ? Color.white : Color.primary)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let sub: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(sub)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

struct BalancePill: View {
    let balance: Double
    private var text: String {
        if balance > 0.004 { return "Due \(rupees(balance))" }
        if balance < -0.004 { return "Advance \(rupees(-balance))" }
        return "All settled"
    }
    private var color: Color {
        if balance > 0.004 { return .pendAmber }
        if balance < -0.004 { return .specialBlue }
        return .okGreen
    }
    var body: some View {
        Text(text)
            .font(.caption.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct ToastView: View {
    @Environment(Toaster.self) private var toaster

    var body: some View {
        if let msg = toaster.message {
            HStack(spacing: 12) {
                Text(msg)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let undo = toaster.undo {
                    Button("Undo") {
                        undo()
                        toaster.hide()
                    }
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.16), in: Capsule())
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, toaster.undo == nil ? 16 : 6)
            .padding(.vertical, 8)
            .background(Color(red: 0.08, green: 0.13, blue: 0.17), in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            .padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct EditTarget: Identifiable {
    let ymd: YMD
    var id: String { ymd.key }
}

struct EmptyState: View {
    let title: String
    let message: String
    var icon: String = "waterbottle"
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Color.brand.opacity(0.7))
                .frame(width: 52, height: 52)
                .background(Color.brand.opacity(0.08), in: Circle())
            Text(title).font(.subheadline.weight(.semibold))
            Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }
}

// MARK: - Sync status

struct SyncBadge: View {
    @Environment(SyncService.self) private var sync
    @State private var showDetails = false

    var body: some View {
        if sync.isSignedIn {
            Button { showDetails = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .symbolEffect(.pulse, isActive: sync.state == .syncing)
                    Text(label).lineLimit(1)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(color.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sync status: \(sync.statusText)")
            .sheet(isPresented: $showDetails) { SyncDetailsSheet() }
        }
    }

    private var label: String {
        switch sync.state {
        case .syncing: return "Syncing"
        case .offline: return sync.pendingCount > 0 ? "Offline · \(sync.pendingCount)" : "Offline"
        case .failed: return "Sync failed"
        default: return sync.pendingCount > 0 ? "\(sync.pendingCount) waiting" : "Synced"
        }
    }

    private var icon: String {
        switch sync.state {
        case .syncing: return "arrow.triangle.2.circlepath"
        case .offline: return "icloud.slash"
        case .failed: return "exclamationmark.icloud"
        default: return sync.pendingCount > 0 ? "icloud.and.arrow.up" : "checkmark.icloud"
        }
    }

    private var color: Color {
        switch sync.state {
        case .offline: return .pendAmber
        case .failed: return .missRed
        case .syncing: return .specialBlue
        default: return sync.pendingCount > 0 ? .pendAmber : .okGreen
        }
    }
}

struct SyncDetailsSheet: View {
    @Environment(SyncService.self) private var sync
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Status", value: sync.statusText)
                    LabeledContent("Last synced", value: sync.lastSynced.map { $0.formatted(.relative(presentation: .named)) } ?? "Never")
                    LabeledContent("Changes waiting", value: "\(sync.pendingCount)")
                    LabeledContent("Conflicts resolved", value: "\(sync.conflictsResolved)")
                    if let email = sync.session?.email { LabeledContent("Account", value: email) }
                } footer: {
                    Text(sync.detailText + " When two devices change the same entry, the most recent edit is kept.")
                }
                Section {
                    Button {
                        Task { await sync.sync(full: true) }
                    } label: {
                        Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(sync.state == .syncing)
                }
            }
            .navigationTitle("Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
