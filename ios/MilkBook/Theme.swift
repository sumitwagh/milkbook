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
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

struct ChipStyle: ButtonStyle {
    var on: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value)
                .font(.title2.weight(.heavy))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2)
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
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let undo = toaster.undo {
                    Button("Undo") {
                        undo()
                        toaster.hide()
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.16), in: Capsule())
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, toaster.undo == nil ? 18 : 8)
            .padding(.vertical, 10)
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
                .font(.system(size: 38))
                .foregroundStyle(Color.brand.opacity(0.7))
                .frame(width: 72, height: 72)
                .background(Color.brand.opacity(0.08), in: Circle())
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}
