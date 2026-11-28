import Foundation
import Observation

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

    init() {}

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

    var data: SettingsData

    init() {
        if let raw = UserDefaults.standard.data(forKey: SettingsStore.storageKey),
           let decoded = try? JSONDecoder().decode(SettingsData.self, from: raw) {
            data = decoded
        } else {
            data = SettingsData.fresh()
            if let raw = try? JSONEncoder().encode(data) {
                UserDefaults.standard.set(raw, forKey: SettingsStore.storageKey)
            }
        }
    }

    func save(sync: Bool = true) {
        var d = data
        if !(d.price >= 0) { d.price = 0 }
        if !(d.qty > 0) { d.qty = 1 }
        d.qty = min(d.qty, 50)
        d.dueDay = min(28, max(1, d.dueDay))
        if d.schedule.isEmpty { d.schedule = [0, 1, 2, 3, 4, 5, 6] }
        if d != data { data = d }
        if let raw = try? JSONEncoder().encode(d) {
            UserDefaults.standard.set(raw, forKey: SettingsStore.storageKey)
        }
        if sync { SyncService.shared.settingsChanged() }
    }
}
