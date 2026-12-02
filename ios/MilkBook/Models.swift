import Foundation
import SwiftData

/// One saved day. Days without a saved entry are worked out from Settings
/// (in automatic mode every scheduled day counts as delivered).
@Model
final class DayEntry {
    @Attribute(.unique) var key: String   // "yyyy-MM-dd"
    var status: String                    // "d" delivered, "n" not delivered, "" note only
    var qty: Double
    var price: Double
    var note: String
    var special: Bool
    var updatedAt: Date

    init(key: String, status: String, qty: Double = 0, price: Double = 0, note: String = "", special: Bool = false) {
        self.key = key
        self.status = status
        self.qty = qty
        self.price = price
        self.note = note
        self.special = special
        self.updatedAt = Date()
    }
}

@Model
final class Payment {
    @Attribute(.unique) var uid: String
    var dateKey: String                   // "yyyy-MM-dd"
    var amount: Double
    var method: String
    var note: String
    var createdAt: Date

    init(uid: String = UUID().uuidString, dateKey: String, amount: Double, method: String, note: String = "") {
        self.uid = uid
        self.dateKey = dateKey
        self.amount = amount
        self.method = method
        self.note = note
        self.createdAt = Date()
    }
}

enum DataStore {
    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: DayEntry.self, Payment.self)
        } catch {
            fatalError("Could not open MilkBook data: \(error)")
        }
    }()
}

// MARK: - Dates

struct YMD: Hashable, Comparable {
    var y: Int
    var m: Int   // 1...12
    var d: Int

    init(y: Int, m: Int, d: Int) { self.y = y; self.m = m; self.d = d }

    init(date: Date) {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        y = c.year ?? 2000; m = c.month ?? 1; d = c.day ?? 1
    }

    init?(key: String) {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        y = p[0]; m = p[1]; d = p[2]
    }

    static var today: YMD { YMD(date: Date()) }

    var key: String { String(format: "%04d-%02d-%02d", y, m, d) }
    var num: Int { y * 10000 + m * 100 + d }
    var ym: YM { YM(y: y, m: m) }
    var date: Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: d)) ?? Date() }
    /// 0 = Sunday ... 6 = Saturday
    var weekday0: Int { Calendar.current.component(.weekday, from: date) - 1 }

    static func < (a: YMD, b: YMD) -> Bool { a.num < b.num }
}

struct YM: Hashable, Comparable, Identifiable {
    var y: Int
    var m: Int
    var id: String { key }
    var key: String { String(format: "%04d-%02d", y, m) }
    static var current: YM { YMD.today.ym }
    var daysInMonth: Int {
        let date = YMD(y: y, m: m, d: 1).date
        return Calendar.current.range(of: .day, in: .month, for: date)?.count ?? 30
    }
    func adding(_ n: Int) -> YM {
        var mm = m + n, yy = y
        while mm > 12 { mm -= 12; yy += 1 }
        while mm < 1 { mm += 12; yy -= 1 }
        return YM(y: yy, m: mm)
    }
    var title: String { YMD(y: y, m: m, d: 1).date.formatted(.dateTime.month(.wide).year()) }
    var short: String { YMD(y: y, m: m, d: 1).date.formatted(.dateTime.month(.abbreviated).year(.twoDigits)) }
    var monthName: String { YMD(y: y, m: m, d: 1).date.formatted(.dateTime.month(.wide)) }

    static func < (a: YM, b: YM) -> Bool { a.y * 100 + a.m < b.y * 100 + b.m }
}

// MARK: - Formatting

/// Currency used for every amount in the app (set from Settings).
enum Money {
    nonisolated(unsafe) static var code = "INR"

    static let choices: [String] = ["INR", "USD", "EUR", "GBP", "AED", "SAR", "QAR", "KWD", "OMR", "BHD", "NPR", "BDT", "PKR",
                                    "LKR", "SGD", "MYR", "IDR", "THB", "PHP", "JPY", "AUD", "NZD", "CAD", "CHF", "KES", "NGN",
                                    "ZAR", "EGP", "TRY", "BRL", "MXN"]

    nonisolated(unsafe) private static var symbols: [String: String] = [:]

    static func symbol(_ c: String = code) -> String {
        if let s = symbols[c] { return s }
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = c
        f.locale = Locale(identifier: c == "INR" ? "en_IN" : "en_US")
        let s = f.currencySymbol ?? c
        // Prefer short local symbols ("$" not "US$") where they are unambiguous for the user.
        let short: [String: String] = ["USD": "$", "AUD": "$", "CAD": "$", "NZD": "$", "SGD": "$", "MXN": "$", "BRL": "R$"]
        let out = short[c] ?? s
        symbols[c] = out
        return out
    }

    static func name(_ c: String) -> String {
        Locale.current.localizedString(forCurrencyCode: c) ?? c
    }

    static var sfSymbol: String {
        switch code {
        case "INR": return "indianrupeesign"
        case "USD", "AUD", "CAD", "NZD", "SGD", "MXN": return "dollarsign"
        case "EUR": return "eurosign"
        case "GBP": return "sterlingsign"
        case "JPY": return "yensign"
        default: return "banknote"
        }
    }

    static func guessCurrency() -> String {
        let c = Locale.current.currency?.identifier ?? "INR"
        return choices.contains(c) ? c : "INR"
    }
}

func rupees(_ v: Double) -> String {
    let r = (v * 100).rounded() / 100
    let loc = Locale(identifier: Money.code == "INR" ? "en_IN" : "en_US")
    let s = abs(r).formatted(.number.precision(.fractionLength(0...2)).locale(loc))
    return (r < 0 ? "−" : "") + Money.symbol() + s
}

func litres(_ q: Double) -> String {
    q.formatted(.number.precision(.fractionLength(0...2))) + " L"
}

func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
