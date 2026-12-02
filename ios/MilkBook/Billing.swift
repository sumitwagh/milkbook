import Foundation
import SwiftUI

enum DayStatus: String {
    case delivered, special, missed, pending, off, future, untracked

    var label: String {
        switch self {
        case .delivered: return "Delivered"
        case .special: return "Special entry"
        case .missed: return "Not delivered"
        case .pending: return "Not updated"
        case .off: return "No delivery day"
        case .future: return "Upcoming"
        case .untracked: return "Before tracking"
        }
    }

    var color: Color {
        switch self {
        case .delivered: return .okGreen
        case .special: return .specialBlue
        case .missed: return .missRed
        case .pending: return .pendAmber
        default: return .secondary
        }
    }

    var isDelivered: Bool { self == .delivered || self == .special }
}

struct EntrySnap: Equatable {
    var status: String
    var qty: Double
    var price: Double
    var note: String
    var special: Bool

    init(status: String, qty: Double, price: Double, note: String, special: Bool) {
        self.status = status; self.qty = qty; self.price = price; self.note = note; self.special = special
    }
    init(_ e: DayEntry) {
        self.init(status: e.status, qty: e.qty, price: e.price, note: e.note, special: e.special)
    }
}

struct PaySnap: Identifiable {
    let id: String
    let dateKey: String
    let amount: Double
    let method: String
    let note: String
}

struct DayInfo: Identifiable {
    let ymd: YMD
    let status: DayStatus
    let qty: Double
    let price: Double
    let note: String
    let auto: Bool
    let hasEntry: Bool
    let isToday: Bool
    let scheduled: Bool
    var id: String { ymd.key }
    var cost: Double { status.isDelivered ? round2(qty * price) : 0 }

    var shortLabel: String {
        switch status {
        case .delivered, .special: return litres(qty)
        case .missed: return "Missed"
        case .pending: return "Update"
        case .off: return "Off"
        default: return ""
        }
    }
}

struct MonthStats: Identifiable {
    let ym: YM
    var days: [DayInfo] = []
    var delivered = 0, special = 0, missed = 0, pending = 0, scheduledSoFar = 0
    var litres: Double = 0
    var cost: Double = 0
    var paid: Double = 0
    var payments: [PaySnap] = []
    var opening: Double = 0
    var closing: Double { round2(opening + cost - paid) }
    var id: String { ym.key }
}

private func formatLitres(_ q: Double) -> String { litres(q) }

extension MonthStats {
    /// A short bill to send to the milkman or family (WhatsApp, Messages…).
    func billText(milkman: String) -> String {
        var l = ["*Milk bill — \(ym.title)*"]
        if !milkman.isEmpty { l.append(milkman) }
        l.append("")
        l.append("Delivered: \(delivered) days · \(formatLitres(litres))")
        if missed > 0 { l.append("Not delivered: \(missed) days") }
        if abs(opening) > 0.004 { l.append("\(opening > 0 ? "Previous balance" : "Advance from earlier"): \(rupees(abs(opening)))") }
        l.append("Milk cost: \(rupees(cost))")
        if paid > 0 { l.append("Paid: \(rupees(paid))") }
        l.append(closing < -0.004 ? "*Advance: \(rupees(-closing))*" : "*Amount due: \(rupees(max(0, closing)))*")
        l.append("")
        l.append("— sent from MilkBook")
        return l.joined(separator: "\n")
    }
}

/// All billing maths in one place, built from the saved records.
struct Book {
    let entries: [String: EntrySnap]
    let pays: [PaySnap]
    let s: SettingsData
    let today: YMD

    init(entries: [DayEntry], payments: [Payment], settings: SettingsData) {
        var dict: [String: EntrySnap] = [:]
        for e in entries { dict[e.key] = EntrySnap(e) }
        self.entries = dict
        self.pays = payments.map { PaySnap(id: $0.uid, dateKey: $0.dateKey, amount: $0.amount, method: $0.method, note: $0.note) }
        self.s = settings
        self.today = .today
    }

    var start: YMD? { YMD(key: s.startKey) }

    func info(_ ymd: YMD) -> DayInfo {
        let e = entries[ymd.key]
        let rate = s.rate(for: ymd)
        let sched = rate.schedule.contains(ymd.weekday0)
        var status: DayStatus
        var q = 0.0, p = 0.0, auto = false
        if let e, e.status == "d" {
            status = e.special ? .special : .delivered
            q = e.qty; p = e.price
        } else if let e, e.status == "n" {
            status = .missed
        } else if let st = start, ymd < st {
            status = .untracked
        } else if ymd > today {
            status = .future
        } else if !sched {
            status = .off
        } else if s.autoDeliver {
            status = .delivered; auto = true; q = rate.qty; p = rate.price
        } else {
            status = .pending
        }
        return DayInfo(ymd: ymd, status: status, qty: q, price: p, note: e?.note ?? "", auto: auto,
                       hasEntry: e != nil, isToday: ymd == today, scheduled: sched)
    }

    func stats(_ ym: YM, opening: Double = 0) -> MonthStats {
        var m = MonthStats(ym: ym)
        m.opening = opening
        for d in 1...ym.daysInMonth {
            let i = info(YMD(y: ym.y, m: ym.m, d: d))
            m.days.append(i)
            switch i.status {
            case .delivered, .special:
                m.delivered += 1; m.litres += i.qty; m.cost += i.cost
                if i.status == .special { m.special += 1 }
            case .missed: m.missed += 1
            case .pending: m.pending += 1
            default: break
            }
            if i.scheduled && i.ymd <= today && i.status != .untracked { m.scheduledSoFar += 1 }
        }
        m.litres = round2(m.litres)
        m.cost = round2(m.cost)
        m.payments = pays.filter { $0.dateKey.hasPrefix(ym.key) }.sorted { $0.dateKey < $1.dateKey }
        m.paid = round2(m.payments.reduce(0) { $0 + $1.amount })
        return m
    }

    /// Every month from the first record to now, each carrying the running balance.
    func ledger() -> [MonthStats] {
        var months: [YM] = [today.ym]
        if let st = start { months.append(st.ym) }
        for k in entries.keys { if let d = YMD(key: k) { months.append(d.ym) } }
        for p in pays { if let d = YMD(key: p.dateKey) { months.append(d.ym) } }
        guard let first = months.min(), let last = months.max() else { return [] }
        var out: [MonthStats] = []
        var cur = first, bal = 0.0, guardCount = 0
        while cur <= last && guardCount < 600 {
            let m = stats(cur, opening: bal)
            bal = m.closing
            out.append(m)
            cur = cur.adding(1)
            guardCount += 1
        }
        return out
    }
}
