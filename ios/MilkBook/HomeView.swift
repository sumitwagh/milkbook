import SwiftUI
import SwiftData
import Charts

struct HomeView: View {
    @Binding var tab: AppTab
    @Environment(SettingsStore.self) private var store
    @Environment(Toaster.self) private var toaster
    @Environment(\.modelContext) private var ctx
    @Query private var entries: [DayEntry]
    @Query private var payments: [Payment]
    @State private var editing: EditTarget?
    @State private var addingPayment = false

    var body: some View {
        let book = Book(entries: entries, payments: payments, settings: store.data)
        let ledger = book.ledger()
        let month = ledger.first { $0.ym == book.today.ym } ?? book.stats(book.today.ym)
        let balance = ledger.last?.closing ?? 0
        let today = book.info(book.today)

        NavigationStack {
            ScrollView {
                VStack(spacing: Layout.sectionSpacing) {
                    if store.data.name.isEmpty { welcome }
                    if month.pending > 0 { pendingBanner(month) }
                    todayCard(today)
                    billCard(month, balance: balance)
                    statsGrid(month, balance: balance)
                    dailyChart(month)
                    if ledger.count > 1 { monthsChart(Array(ledger.suffix(6))) }
                }
                .padding(.horizontal, Layout.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .readableWidth()
            }
            .refreshable { await SyncService.shared.sync(full: true) }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("MilkBook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SyncBadge() } }
            .sheet(item: $editing) { DayEditor(ymd: $0.ymd) }
            .sheet(isPresented: $addingPayment) { PaymentEditor(payment: nil, suggested: max(0, balance)) }
        }
    }

    // MARK: Sections

    private var welcome: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to MilkBook").font(.subheadline.weight(.semibold))
                Text("Add your milkman’s name, price and delivery days.").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Set up") { tab = .settings }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .card()
    }

    private func pendingBanner(_ m: MonthStats) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(m.pending) day\(m.pending == 1 ? "" : "s") not updated").font(.subheadline.weight(.semibold))
                Text("They aren’t billed until you mark them.").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Review") { tab = .calendar }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .card()
    }

    private func todayCard(_ ti: DayInfo) -> some View {
        let s = store.data
        let stateText: String = {
            if ti.status == .missed { return "Not delivered today" }
            if ti.auto { return "Delivered automatically · \(litres(ti.qty))" }
            if ti.status.isDelivered { return "Delivered · \(litres(ti.qty))" }
            if ti.status == .off { return "No delivery scheduled today" }
            return "Not updated yet"
        }()
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name.isEmpty ? "Today" : "Today · \(s.name)")
                    .font(.footnote.weight(.semibold))
                    .opacity(0.85)
                    .lineLimit(1)
                Text(ti.ymd.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.title2.weight(.bold))
                    .minimumScaleFactor(0.8)
                    .lineLimit(1)
            }
            Label(stateText, systemImage: ti.status == .missed ? "xmark.circle.fill" : "checkmark.circle.fill")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.white.opacity(0.16), in: Capsule())

            HStack(spacing: 10) {
                if s.autoDeliver {
                    if ti.status == .missed {
                        BigButton(title: "He delivered after all", sub: "Undo “not delivered”", primary: true) {
                            change(ti.ymd, "Back to delivered") { Actions.clearStatus(ti.ymd, ctx) }
                        }
                    } else {
                        BigButton(title: "Milk not delivered", sub: "Tap only if he didn’t come", primary: true) {
                            change(ti.ymd, "Today marked not delivered") { Actions.markMissed(ti.ymd, ctx) }
                        }
                    }
                    BigButton(title: "Change quantity", sub: "\(litres(ti.qty > 0 ? ti.qty : s.rate(for: .today).qty)) today", primary: false) {
                        editing = EditTarget(ymd: ti.ymd)
                    }
                } else {
                    BigButton(title: ti.status.isDelivered ? "✓ Delivered" : "Milk delivered",
                              sub: "\(litres(ti.status.isDelivered ? ti.qty : s.rate(for: .today).qty)) · \(rupees(ti.status.isDelivered ? ti.cost : s.rate(for: .today).qty * s.rate(for: .today).price))",
                              primary: true) {
                        if ti.status.isDelivered {
                            change(ti.ymd, "Today’s entry cleared") { Actions.clearStatus(ti.ymd, ctx) }
                        } else {
                            change(ti.ymd, "Today marked delivered") { Actions.markDelivered(ti.ymd, ctx) }
                        }
                    }
                    BigButton(title: ti.status == .missed ? "✕ Not delivered" : "Not delivered", sub: "Won’t be billed", primary: false) {
                        if ti.status == .missed {
                            change(ti.ymd, "Today’s entry cleared") { Actions.clearStatus(ti.ymd, ctx) }
                        } else {
                            change(ti.ymd, "Today marked not delivered") { Actions.markMissed(ti.ymd, ctx) }
                        }
                    }
                }
            }

            Button {
                editing = EditTarget(ymd: ti.ymd)
            } label: {
                Text(ti.note.isEmpty ? "Add a note for today" : "Note: \(ti.note)")
                    .font(.footnote.weight(.semibold))
                    .underline()
                    .lineLimit(1)
                    .frame(minHeight: 28)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [.brand, .brandDeep], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(alignment: .topTrailing) {
            Image(systemName: "waterbottle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.white.opacity(0.12))
                .padding(14)
                .allowsHitTesting(false)
        }
    }

    private func billCard(_ m: MonthStats, balance: Double) -> some View {
        let paidPct = m.cost > 0 ? min(1, m.paid / m.cost) : (m.paid > 0 ? 1 : 0)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(m.ym.monthName) bill").font(.headline)
                Spacer()
                BalancePill(balance: balance)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(rupees(m.cost))
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                Text("\(m.delivered) deliver\(m.delivered == 1 ? "y" : "ies") · \(litres(m.litres))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: paidPct).tint(.okGreen)
                HStack {
                    Text("Paid \(rupees(m.paid))")
                    Spacer()
                    Text("\(Int((paidPct * 100).rounded()))%")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            VStack(spacing: 6) {
                if abs(m.opening) > 0.004 {
                    row(m.opening > 0 ? "Carried from earlier" : "Advance from earlier", rupees(abs(m.opening)))
                }
                row("This month’s milk", rupees(m.cost))
                row("Paid this month", (m.paid > 0 ? "−" : "") + rupees(m.paid))
                row(balance < -0.004 ? "Advance balance" : "Outstanding balance", rupees(abs(balance)), bold: true)
            }
            HStack(spacing: 10) {
                Button {
                    addingPayment = true
                } label: {
                    Label("Record payment", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    tab = .reports
                } label: {
                    Text("View report")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
            }
        }
        .card()
    }

    private func row(_ k: String, _ v: String, bold: Bool = false) -> some View {
        HStack {
            Text(k).foregroundStyle(bold ? Color.primary : Color.secondary)
            Spacer()
            Text(v).monospacedDigit()
        }
        .font(bold ? .subheadline.weight(.bold) : .subheadline)
    }

    private func statsGrid(_ m: MonthStats, balance: Double) -> some View {
        let next = m.ym.adding(1)
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: cols, spacing: 10) {
            StatCard(title: "Deliveries", value: "\(m.delivered)", sub: "of \(m.scheduledSoFar) delivery days so far",
                     icon: "checkmark", tint: .okGreen)
            StatCard(title: "Milk received", value: litres(m.litres),
                     sub: m.delivered > 0 ? "Avg \(litres(round2(m.litres / Double(m.delivered)))) a day" : "No deliveries yet",
                     icon: "drop.fill", tint: .specialBlue)
            StatCard(title: "Missed", value: "\(m.missed)", sub: m.missed > 0 ? "Not billed" : "No missed deliveries",
                     icon: "xmark", tint: .missRed)
            StatCard(title: "Milk cost", value: rupees(m.cost), sub: m.ym.title, icon: Money.sfSymbol, tint: .brand)
            StatCard(title: "Paid", value: rupees(m.paid),
                     sub: "\(m.payments.count) payment\(m.payments.count == 1 ? "" : "s") this month",
                     icon: "wallet.pass", tint: .okGreen)
            StatCard(title: balance < -0.004 ? "Advance" : "Outstanding", value: rupees(abs(balance)),
                     sub: balance > 0.004 ? "Due by \(store.data.dueDay) \(next.monthName)" : (balance < -0.004 ? "Adjusts against next bills" : "Nothing to pay"),
                     icon: "scalemass", tint: .pendAmber)
        }
    }

    private func dailyChart(_ m: MonthStats) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Milk received each day").font(.subheadline.weight(.semibold))
            Chart(m.days) { d in
                if d.qty > 0 {
                    BarMark(x: .value("Day", "\(d.ymd.d)"), y: .value("Litres", d.qty), width: .ratio(0.6))
                        .foregroundStyle(d.status.color.opacity(d.auto ? 0.6 : 1))
                        .cornerRadius(3)
                } else if d.status == .missed || d.status == .pending {
                    BarMark(x: .value("Day", "\(d.ymd.d)"), y: .value("Litres", 0.06), width: .ratio(0.6))
                        .foregroundStyle(d.status.color)
                        .cornerRadius(2)
                }
            }
            .chartXScale(domain: m.days.map { "\($0.ymd.d)" })
            .chartXAxis {
                AxisMarks(values: ["1", "8", "15", "22", "29"].filter { (Int($0) ?? 0) <= m.days.count })
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 150)
            HStack(spacing: 14) {
                legend("Delivered", .okGreen)
                legend("Special", .specialBlue)
                legend("Missed", .missRed)
            }
        }
        .card()
    }

    private func monthsChart(_ months: [MonthStats]) -> some View {
        struct Bar: Identifiable { let id = UUID(); let month: String; let kind: String; let value: Double }
        let bars = months.flatMap { [Bar(month: $0.ym.short, kind: "Bill", value: $0.cost), Bar(month: $0.ym.short, kind: "Paid", value: $0.paid)] }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Bill vs paid").font(.subheadline.weight(.semibold))
            Chart(bars) { b in
                BarMark(x: .value("Month", b.month), y: .value("Amount", b.value))
                    .foregroundStyle(by: .value("Type", b.kind))
                    .position(by: .value("Type", b.kind))
                    .cornerRadius(3)
            }
            .chartForegroundStyleScale(["Bill": Color.brand, "Paid": Color.okGreen])
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 150)
        }
        .card()
    }

    private func legend(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 10)
            Text(t).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func change(_ ymd: YMD, _ message: String, _ apply: () -> Void) {
        let before = Actions.snapshot(ymd, ctx)
        apply()
        Actions.haptic()
        let context = ctx
        toaster.show(message) { Actions.restore(ymd, before, context) }
    }
}

struct BigButton: View {
    let title: String
    let sub: String
    let primary: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(sub)
                    .font(.caption2.weight(.medium))
                    .opacity(0.8)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 8)
            .foregroundStyle(primary ? Color.brandDeep : Color.white)
            .background(primary ? Color.white : Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(primary ? 0 : 0.35), lineWidth: 1)
            )
        }
        .buttonStyle(PressStyle())
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
