import Foundation
import Observation

/// A price/quantity/schedule that applies from `from` (yyyy-MM-dd) until the next rate starts.
/// Keeping these means changing the price never rewrites bills that are already settled.
struct Rate: Codable, Equatable, Hashable {
    var from: String
    var price: Double
    var qty: Double
    var schedule: [Int]
}

struct SettingsData: Codable, Equatable {
    var name: String = ""
    var phone: String = ""
    var price: Double = 60
    var qty: Double = 1
    var schedule: [Int] = [0, 1, 2, 3, 4, 5, 6]   // 0 = Sunday
    var autoDeliver: Bool = true
    var startKey: String = ""
    var dueDay: Int = 5
    var reminderOn: Bool = false
    var reminderMinutes: Int = 20 * 60
    var currency: String = "INR"
    var rates: [Rate] = []

    init() {}

    /// The price, quantity and delivery days that applied on a given day.
    func rate(for ymd: YMD) -> Rate {
        var hit: Rate?
        for r in rates {
            guard let f = YMD(key: r.from) else { continue }
            if f <= ymd { hit = r } else { break }
        }
        return hit ?? Rate(from: "", price: price, qty: qty, schedule: schedule)
    }

    /// A change of price, quantity or days that starts on a future date, if one is scheduled.
    var upcomingRate: Rate? {
        rates.first { (YMD(key: $0.from) ?? .today) > YMD.today }
    }

    /// Applies new values from `from` onwards (or to every day when `from` is nil), keeping earlier days as they were.
    mutating func applyRate(price p: Double, qty q: Double, schedule sc: [Int], from: YMD?) {
        let sched = sc.sorted()
        if let from {
            var r = rates.isEmpty ? [Rate(from: "2000-01-01", price: price, qty: qty, schedule: schedule)] : rates
            r = r.filter { $0.from < from.key }
            r.append(Rate(from: from.key, price: p, qty: q, schedule: sched))
            rates = r
        } else {
            rates = []
        }
        price = p; qty = q; schedule = sched
    }

    mutating func normalizeRates() {
        rates = rates.filter { YMD(key: $0.from) != nil }
            .map { Rate(from: $0.from, price: max(0, $0.price), qty: $0.qty > 0 ? min($0.qty, 50) : 1,
                        schedule: $0.schedule.filter { (0...6).contains($0) }.isEmpty ? [0, 1, 2, 3, 4, 5, 6] : $0.schedule) }
            .sorted { $0.from < $1.from }
        if currency.count != 3 { currency = "INR" }
    }

    // Tolerant decoding so older saved settings never fail to load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SettingsData()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? d.phone
        price = try c.decodeIfPresent(Double.self, forKey: .price) ?? d.price
        qty = try c.decodeIfPresent(Double.self, forKey: .qty) ?? d.qty
        schedule = try c.decodeIfPresent([Int].self, forKey: .schedule) ?? d.schedule
        autoDeliver = try c.decodeIfPresent(Bool.self, forKey: .autoDeliver) ?? d.autoDeliver
        startKey = try c.decodeIfPresent(String.self, forKey: .startKey) ?? d.startKey
        dueDay = try c.decodeIfPresent(Int.self, forKey: .dueDay) ?? d.dueDay
        reminderOn = try c.decodeIfPresent(Bool.self, forKey: .reminderOn) ?? d.reminderOn
        reminderMinutes = try c.decodeIfPresent(Int.self, forKey: .reminderMinutes) ?? d.reminderMinutes
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? d.currency
        rates = (try? c.decodeIfPresent([Rate].self, forKey: .rates)) ?? d.rates
    }

    static func fresh() -> SettingsData {
        var s = SettingsData()
        let t = YMD.today
        s.startKey = YMD(y: t.y, m: t.m, d: 1).key
        return s
    }
}

@MainActor
@Observable
final class SettingsStore {
    static let shared = SettingsStore()
    private static let storageKey = "milkbook.settings.v1"

    var data: SettingsData {
        didSet { Money.code = data.currency }
    }

    init() {
        if let raw = UserDefaults.standard.data(forKey: SettingsStore.storageKey),
           let decoded = try? JSONDecoder().decode(SettingsData.self, from: raw) {
            data = decoded
        } else {
            data = SettingsData.fresh()
            data.currency = Money.guessCurrency()
            if let raw = try? JSONEncoder().encode(data) {
                UserDefaults.standard.set(raw, forKey: SettingsStore.storageKey)
            }
        }
        Money.code = data.currency
    }

    func save(sync: Bool = true) {
        var d = data
        if !(d.price >= 0) { d.price = 0 }
        if !(d.qty > 0) { d.qty = 1 }
        d.qty = min(d.qty, 50)
        d.dueDay = min(28, max(1, d.dueDay))
        if d.schedule.isEmpty { d.schedule = [0, 1, 2, 3, 4, 5, 6] }
        d.normalizeRates()
        if d != data { data = d }
        Money.code = d.currency
        if let raw = try? JSONEncoder().encode(d) {
            UserDefaults.standard.set(raw, forKey: SettingsStore.storageKey)
        }
        if sync { SyncService.shared.settingsChanged() }
    }
}
