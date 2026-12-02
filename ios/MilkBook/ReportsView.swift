import SwiftUI
import SwiftData

struct ReportsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.modelContext) private var ctx
    @Query private var entries: [DayEntry]
    @Query private var payments: [Payment]
    @State private var selected: YM = .current
    @State private var share: ShareItem?
    @State private var editing: EditTarget?
    @State private var billText: String?

    var body: some View {
        let book = Book(entries: entries, payments: payments, settings: store.data)
        let ledger = book.ledger()
        let m = ledger.first { $0.ym == selected } ?? book.stats(selected)
        let rows = m.days.filter { $0.status != .future && $0.status != .untracked }

        NavigationStack {
            ScrollView {
                VStack(spacing: Layout.sectionSpacing) {
                    HStack {
                        Button { selected = selected.adding(-1) } label: {
                            Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
                        }
                        Spacer()
                        Menu {
                            ForEach(Array(ledger.reversed())) { o in
                                Button(o.ym.title) { selected = o.ym }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(selected.title).font(.headline)
                                Image(systemName: "chevron.down").font(.caption.weight(.bold))
                            }
                            .foregroundStyle(Color.primary)
                        }
                        Spacer()
                        Button { selected = selected.adding(1) } label: {
                            Image(systemName: "chevron.right").font(.headline).frame(width: 44, height: 44)
                        }
                    }
                    .padding(.vertical, -6)
                    .card()

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        StatCard(title: "Delivery days", value: "\(m.delivered)",
                                 sub: "\(m.special) special" + (m.pending > 0 ? " · \(m.pending) not updated" : ""),
                                 icon: "checkmark", tint: .okGreen)
                        StatCard(title: "Missed days", value: "\(m.missed)", sub: "Excluded from bill", icon: "xmark", tint: .missRed)
                        StatCard(title: "Litres", value: litres(m.litres), sub: m.ym.title, icon: "drop.fill", tint: .specialBlue)
                        StatCard(title: "Milk cost", value: rupees(m.cost), sub: "This month only", icon: Money.sfSymbol, tint: .brand)
                        StatCard(title: "Payments", value: rupees(m.paid),
                                 sub: "\(m.payments.count) payment\(m.payments.count == 1 ? "" : "s")", icon: "wallet.pass", tint: .okGreen)
                        StatCard(title: m.closing < -0.004 ? "Advance" : "Outstanding", value: rupees(abs(m.closing)),
                                 sub: "At month end", icon: "scalemass", tint: .pendAmber)
                    }

                    VStack(spacing: 8) {
                        Text("Bill summary").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                        line("Opening balance", rupees(m.opening))
                        line("Milk this month", "+" + rupees(m.cost))
                        line("Payments", (m.paid > 0 ? "−" : "") + rupees(m.paid))
                        Divider()
                        line(m.closing < -0.004 ? "Advance" : "Outstanding", rupees(abs(m.closing)), bold: true)
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Day by day").font(.subheadline.weight(.semibold))
                        if rows.isEmpty {
                            EmptyState(title: "Nothing to show", message: "This month has no tracked days.")
                        } else {
                            ForEach(rows) { i in
                                Button { editing = EditTarget(ymd: i.ymd) } label: { dayRow(i) }
                                    .buttonStyle(.plain)
                                if i.id != rows.last?.id { Divider() }
                            }
                        }
                    }
                    .card()

                    if !m.payments.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Payments this month").font(.subheadline.weight(.semibold))
                            ForEach(m.payments) { p in
                                HStack {
                                    Text(dateText(p.dateKey)).font(.subheadline)
                                    Text(p.method).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(rupees(p.amount)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                            }
                        }
                        .card()
                    }
                }
                .padding(.horizontal, Layout.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .readableWidth()
            }
            .refreshable { await SyncService.shared.sync(full: true) }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Reports")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { billText = m.billText(milkman: store.data.name) } label: {
                            Label("Share bill as a message", systemImage: "message")
                        }
                        Button { if let u = Exporter.pdf(m, settings: store.data) { share = ShareItem(url: u) } } label: {
                            Label("PDF bill", systemImage: "doc.richtext")
                        }
                        Button { if let u = Exporter.csv(m, ledger: ledger, settings: store.data) { share = ShareItem(url: u) } } label: {
                            Label("Spreadsheet (Excel / Numbers)", systemImage: "tablecells")
                        }
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .sheet(item: $share) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
            .sheet(isPresented: Binding(get: { billText != nil }, set: { if !$0 { billText = nil } })) {
                ShareSheet(items: [billText ?? ""]).ignoresSafeArea()
            }
            .sheet(item: $editing) { DayEditor(ymd: $0.ymd) }
        }
    }

    private func line(_ k: String, _ v: String, bold: Bool = false) -> some View {
        HStack {
            Text(k).foregroundStyle(bold ? Color.primary : Color.secondary)
            Spacer()
            Text(v).monospacedDigit()
        }
        .font(bold ? .subheadline.weight(.bold) : .subheadline)
    }

    private func dayRow(_ i: DayInfo) -> some View {
        HStack(spacing: 10) {
            Text(i.ymd.date.formatted(.dateTime.day().weekday(.abbreviated)))
                .font(.subheadline)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 64, alignment: .leading)
            Text(i.status.label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(i.status.color)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(i.status.color.opacity(0.12), in: Capsule())
            if !i.note.isEmpty {
                Image(systemName: "note.text").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(i.cost > 0 ? rupees(i.cost) : "—").font(.subheadline.weight(.semibold)).monospacedDigit()
                if i.qty > 0 { Text(litres(i.qty)).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}
