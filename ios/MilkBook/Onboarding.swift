import SwiftUI

/// First-launch experience: a short welcome, then sign-in, then (for new records) the milkman’s details.
struct OnboardingFlow: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncService.self) private var sync
    @Environment(SettingsStore.self) private var store
    @AppStorage("milkbook.onboarded") private var onboarded = false
    @State private var step: Step = .welcome
    @State private var waiting = false

    private enum Step { case welcome, signIn, setup }

    var body: some View {
        ZStack {
            switch step {
            case .welcome:
                WelcomePager { withAnimation(.snappy) { step = .signIn } }
                    .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
            case .signIn:
                NavigationStack {
                    AuthScreen(context: .onboarding, onSignedIn: afterSignIn, onSkip: {
                        withAnimation(.snappy) { step = .setup }
                    })
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { withAnimation(.snappy) { step = .welcome } } label: {
                                Label("Back", systemImage: "chevron.left")
                            }
                        }
                    }
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            case .setup:
                SetupStep(onDone: finish)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if waiting {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text("Getting your records…").font(.headline)
                }
                .padding(28)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .interactiveDismissDisabled()
    }

    /// After signing in, wait briefly for the first sync so we know whether this household is already set up.
    private func afterSignIn() {
        waiting = true
        Task {
            for _ in 0..<30 {
                if case .synced = sync.state { break }
                if case .failed = sync.state { break }
                if case .offline = sync.state { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            waiting = false
            if store.data.name.isEmpty {
                withAnimation(.snappy) { step = .setup }
            } else {
                finish()
            }
        }
    }

    private func finish() {
        onboarded = true
        dismiss()
    }
}

// MARK: - Welcome pages

private struct WelcomePage: Identifiable {
    let id: Int
    let icon: String
    let tint: Color
    let title: String
    let text: String
    let badgeIcon: String
    let badgeText: String
}

struct WelcomePager: View {
    var onContinue: () -> Void
    @State private var page = 0

    private let pages: [WelcomePage] = [
        WelcomePage(id: 0, icon: "drop.fill", tint: .brand,
                    title: "Milk, minus the maths",
                    text: "MilkBook keeps your daily milk record and works out the bill for you.",
                    badgeIcon: "checkmark.circle.fill", badgeText: "Every delivery day counted automatically"),
        WelcomePage(id: 1, icon: "calendar", tint: .missRed,
                    title: "Tap only the missed days",
                    text: "Milk didn’t come? One tap from Home, the calendar, the daily reminder or Siri.",
                    badgeIcon: "suitcase.fill", badgeText: "Away? Mark a whole range at once"),
        WelcomePage(id: 2, icon: "indianrupeesign", tint: .okGreen,
                    title: "Bills that work themselves out",
                    text: "Payments, part-payments and advances, with a running balance month to month.",
                    badgeIcon: "square.and.arrow.up.fill", badgeText: "Share the bill on WhatsApp or as a PDF"),
        WelcomePage(id: 3, icon: "person.2.fill", tint: .specialBlue,
                    title: "Share with your family",
                    text: "Everyone in your household sees the same records — on iPhone, iPad, Mac and the web.",
                    badgeIcon: "lock.fill", badgeText: "Private: no ads, no tracking"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < pages.count - 1 {
                    Button("Skip", action: onContinue)
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 52)

            TabView(selection: $page) {
                ForEach(pages) { p in
                    pageView(p).tag(p.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 8) {
                ForEach(pages) { p in
                    Capsule()
                        .fill(p.id == page ? Color.brand : Color(.tertiaryLabel))
                        .frame(width: p.id == page ? 22 : 8, height: 8)
                        .animation(.snappy, value: page)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of \(pages.count)")
            .padding(.bottom, 24)

            Button {
                if page < pages.count - 1 { withAnimation(.snappy) { page += 1 } } else { onContinue() }
            } label: {
                Text(page < pages.count - 1 ? "Continue" : "Get started")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 14))
            .padding(.horizontal, 24)
            .frame(maxWidth: 460)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func pageView(_ p: WelcomePage) -> some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            ZStack {
                Circle().fill(p.tint.opacity(0.12)).frame(width: 220, height: 220)
                Circle().fill(p.tint.opacity(0.18)).frame(width: 156, height: 156)
                Image(systemName: p.id == 2 ? Money.sfSymbol : p.icon)
                    .font(.system(size: 60, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 112, height: 112)
                    .background(
                        LinearGradient(colors: [p.tint, p.tint.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 30, style: .continuous)
                    )
                    .shadow(color: p.tint.opacity(0.35), radius: 18, y: 10)
            }
            .accessibilityHidden(true)
            VStack(spacing: 12) {
                Text(p.title)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                Text(p.text)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Label(p.badgeText, systemImage: p.badgeIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.tint)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(p.tint.opacity(0.1), in: Capsule())
                        .padding(.top, 4)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: 520)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Milkman details

struct SetupStep: View {
    var onDone: () -> Void
    @Environment(SettingsStore.self) private var store
    @State private var name = ""
    @State private var priceText = ""
    @State private var qty: Double = 1
    @State private var currency = "INR"
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Set up your milkman").font(.title2.bold())
                        Text("Three quick details and your bill works itself out. You can change them any time in Settings.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section("Milkman") {
                    TextField("Name, e.g. Ramesh Dairy", text: $name)
                        .textInputAutocapitalization(.words)
                }
                Section {
                    HStack {
                        Text("Price per litre")
                        Spacer()
                        Text(Money.symbol(currency)).foregroundStyle(.secondary)
                        TextField("60", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                    }
                    Stepper(value: $qty, in: 0.25...20, step: 0.25) {
                        HStack { Text("Litres a day"); Spacer(); Text(litres(qty)).monospacedDigit().foregroundStyle(.secondary) }
                    }
                    Picker("Currency", selection: $currency) {
                        ForEach(Money.choices, id: \.self) { c in Text("\(Money.name(c)) (\(Money.symbol(c)))").tag(c) }
                    }
                } header: {
                    Text("Milk & price")
                } footer: {
                    Text("Every delivery day counts automatically at this quantity. You only mark the days milk didn’t come.")
                }
                if let error { Section { Text(error).foregroundStyle(Color.missRed) } }
                Section {
                    Button { save() } label: {
                        Text("Start tracking").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Skip", action: onDone) } }
            .onAppear {
                let d = store.data
                name = d.name
                priceText = d.price.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
                qty = d.qty
                currency = d.currency
            }
        }
    }

    private func save() {
        guard let p = Double(priceText.replacingOccurrences(of: ",", with: ".")), p >= 0, p < 100_000 else {
            error = "Enter the price per litre."; return
        }
        var d = store.data
        d.name = String(name.trimmingCharacters(in: .whitespaces).prefix(60))
        d.currency = currency
        if d.rates.isEmpty {
            d.price = round2(p)
            d.qty = qty
        } else {
            d.applyRate(price: round2(p), qty: qty, schedule: d.schedule, from: .today)
        }
        store.data = d
        store.save()
        onDone()
    }
}
