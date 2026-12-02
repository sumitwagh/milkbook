import SwiftUI
import SwiftData

struct CalendarScreen: View {
    @Environment(SettingsStore.self) private var store
    @Environment(Toaster.self) private var toaster
    @Environment(\.modelContext) private var ctx
    @Query private var entries: [DayEntry]
    @Query private var payments: [Payment]
    @State private var ym: YM = .current
    @State private var editing: EditTarget?
    @State private var oneTap = true
    @State private var popKey: String?
    @State private var away = false

    private let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    var body: some View {
        let book = Book(entries: entries, payments: payments, settings: store.data)
        let m = book.stats(ym)
        let firstWeekday = YMD(y: ym.y, m: ym.m, d: 1).weekday0
        let changes = Array(m.days.filter { $0.hasEntry }.reversed())
        let quick = store.data.autoDeliver && oneTap

        NavigationStack {
            ScrollView {
                VStack(spacing: Layout.sectionSpacing) {
                    VStack(spacing: 10) {
                        header
                        if store.data.autoDeliver {
                            Toggle(isOn: $oneTap) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("One-tap “not delivered”").font(.subheadline.weight(.semibold))
                                    Text(oneTap ? "Tap a day to mark it red, tap again to undo. Hold for details."
                                                : "Tap a day to change quantity, price or notes.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .tint(.brand)
                        } else {
                            Text("Tap a day to mark it. Press and hold for quick options.")
                                .font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        LazyVGrid(columns: cols, spacing: 6) {
                            ForEach(0..<7, id: \.self) { i in
                                Text(weekdays[i])
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(store.data.schedule.contains(i) ? Color.secondary : Color.secondary.opacity(0.4))
                            }
                        }
                        LazyVGrid(columns: cols, spacing: 6) {
                            ForEach(0..<firstWeekday, id: \.self) { _ in
                                Color.clear.frame(height: 50)
                            }
                            ForEach(m.days) { info in
                                DayCell(info: info, pop: popKey == info.id)
                                    .onTapGesture { tap(info, quick: quick) }
                                    .contextMenu { menu(info) }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("\(info.ymd.date.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(info.status.label)")
                                    .accessibilityAddTraits(.isButton)
                            }
                        }
                        legend
                    }
                    .card()

                    summary(m)

                    VStack(alignment: .leading, spacing: 10) {
                        Text(store.data.autoDeliver ? "Changes this month" : "Daily history").font(.subheadline.weight(.semibold))
                        if changes.isEmpty {
                            EmptyState(title: store.data.autoDeliver ? "No missed days" : "No entries yet",
                                       message: store.data.autoDeliver
                                       ? "Every delivery day was counted automatically. Days you mark not delivered or edit appear here."
                                       : "Tap a date above to mark it.")
                        } else {
                            ForEach(changes) { info in
                                Button { editing = EditTarget(ymd: info.ymd) } label: { historyRow(info) }
                                    .buttonStyle(.plain)
                                if info.id != changes.last?.id { Divider() }
                            }
                        }
                    }
                    .card()
                }
                .padding(.horizontal, Layout.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .readableWidth()
            }
            .refreshable { await SyncService.shared.sync(full: true) }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { away = true } label: { Label("Away for a few days", systemImage: "suitcase") }
                }
                if ym != .current {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Today") { withAnimation { ym = .current } }
                    }
                }
            }
            .sheet(item: $editing) { DayEditor(ymd: $0.ymd) }
            .sheet(isPresented: $away) { AwaySheet() }
        }
    }

    private var header: some View {
        HStack {
            Button { withAnimation { ym = ym.adding(-1) } } label: {
                Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
            }
            Spacer()
            Text(ym.title).font(.headline).monospacedDigit()
            Spacer()
            Button { withAnimation { ym = ym.adding(1) } } label: {
                Image(systemName: "chevron.right").font(.headline).frame(width: 44, height: 44)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            dot("Delivered", .okGreen)
            dot("Not delivered", .missRed)
            if !store.data.autoDeliver { dot("Not updated", .pendAmber) }
            dot("Special", .specialBlue)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dot(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 8, height: 8); Text(t) }
    }

    private func summary(_ m: MonthStats) -> some View {
        VStack(spacing: 12) {
            HStack {
                summaryItem("\(m.delivered)", "delivered")
                summaryItem("\(m.missed)", "missed")
                summaryItem(litres(m.litres), "received")
                summaryItem(rupees(m.cost), "bill")
            }
            if m.pending > 0 {
                Button {
                    markAllPending(m)
                } label: {
                    Text("Mark \(m.pending) pending day\(m.pending == 1 ? "" : "s") as delivered")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .card()
    }

    private func summaryItem(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.subheadline.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(l).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func historyRow(_ i: DayInfo) -> some View {
        HStack(spacing: 12) {
            Text("\(i.ymd.d)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(i.status.color)
                .frame(width: 34, height: 34)
                .background(i.status.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(i.ymd.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))).font(.subheadline.weight(.medium))
                Text(i.note.isEmpty ? i.status.label : "\(i.status.label) · \(i.note)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if i.cost > 0 {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(rupees(i.cost)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    Text("\(litres(i.qty)) × \(rupees(i.price))").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func menu(_ info: DayInfo) -> some View {
        Button { editing = EditTarget(ymd: info.ymd) } label: { Label("Edit details", systemImage: "square.and.pencil") }
        if info.ymd <= YMD.today && info.status != .delivered && info.status != .special {
            Button { change(info.ymd, "Marked delivered") { Actions.markDelivered(info.ymd, ctx) } } label: {
                Label("Delivered", systemImage: "checkmark.circle")
            }
        }
        if info.status != .missed {
            Button { change(info.ymd, "Marked not delivered") { Actions.markMissed(info.ymd, ctx) } } label: {
                Label("Not delivered", systemImage: "xmark.circle")
            }
        }
        if info.hasEntry {
            Button(role: .destructive) { change(info.ymd, "Entry cleared") { Actions.clearStatus(info.ymd, ctx) } } label: {
                Label(store.data.autoDeliver ? "Back to automatic" : "Clear", systemImage: "arrow.uturn.backward")
            }
        }
    }

    private func tap(_ info: DayInfo, quick: Bool) {
        guard info.status != .untracked else { return }
        if quick {
            if info.status == .missed {
                change(info.ymd, "\(info.ymd.date.formatted(.dateTime.day().month(.abbreviated))) back to delivered") {
                    Actions.clearStatus(info.ymd, ctx)
                }
            } else {
                change(info.ymd, "\(info.ymd.date.formatted(.dateTime.day().month(.abbreviated))) marked not delivered") {
                    Actions.markMissed(info.ymd, ctx)
                }
            }
        } else {
            editing = EditTarget(ymd: info.ymd)
        }
    }

    private func change(_ ymd: YMD, _ message: String, _ apply: () -> Void) {
        let before = Actions.snapshot(ymd, ctx)
        withAnimation(.spring(duration: 0.3)) { apply() }
        popKey = ymd.key
        Actions.haptic()
        let context = ctx
        toaster.show(message) { Actions.restore(ymd, before, context) }
    }

    private func markAllPending(_ m: MonthStats) {
        let targets = m.days.filter { $0.status == .pending }.map(\.ymd)
        let befores = targets.map { ($0, Actions.snapshot($0, ctx)) }
        for d in targets { Actions.markDelivered(d, ctx) }
        Actions.haptic()
        let context = ctx
        toaster.show("\(targets.count) day\(targets.count == 1 ? "" : "s") marked delivered") {
            for (d, snap) in befores { Actions.restore(d, snap, context) }
        }
    }
}

struct DayCell: View {
    let info: DayInfo
    var pop: Bool = false

    private var background: Color {
        switch info.status {
        case .delivered, .special, .missed, .pending:
            return info.status.color.opacity(info.auto ? 0.09 : 0.16)
        case .future:
            return .clear
        default:
            return Color(.tertiarySystemFill).opacity(0.5)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                Text("\(info.ymd.d)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle([DayStatus.off, .future, .untracked].contains(info.status) ? Color.secondary : Color.primary)
                Spacer(minLength: 0)
                if info.status.isDelivered || info.status == .missed || info.status == .pending {
                    Circle().fill(info.status.color).frame(width: 7, height: 7).padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Text(info.shortLabel)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(info.status.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !info.note.isEmpty {
                    Spacer(minLength: 0)
                    Image(systemName: "note.text").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50)
        .background(background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(info.isToday ? Color.brand : Color.primary.opacity(info.status == .future ? 0.15 : 0.06),
                              style: StrokeStyle(lineWidth: info.isToday ? 2.5 : 1, dash: info.status == .future ? [3, 3] : []))
        )
        .phaseAnimator([false, true], trigger: pop) { view, phase in
            view.scaleEffect(phase && pop ? 1.06 : 1)
        }
        .contentShape(Rectangle())
    }
}
