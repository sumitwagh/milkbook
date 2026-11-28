import Foundation
import UserNotifications

enum Reminders {
    static let categoryID = "MILK_DAILY"
    static let notDeliveredAction = "NOT_DELIVERED"
    static let deliveredAction = "DELIVERED"
    private static let requestID = "milk-daily"

    static func registerCategory() {
        let notDelivered = UNNotificationAction(identifier: notDeliveredAction, title: "Milk not delivered", options: [])
        let delivered = UNNotificationAction(identifier: deliveredAction, title: "Delivered", options: [])
        let category = UNNotificationCategory(identifier: categoryID, actions: [notDelivered, delivered],
                                              intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    static func apply(_ s: SettingsData) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestID])
        guard s.reminderOn else { return }
        let hour = s.reminderMinutes / 60
        let minute = s.reminderMinutes % 60
        let auto = s.autoDeliver
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Did the milk come today?"
            content.body = auto
                ? "It’s counted as delivered. Press and hold to mark it not delivered."
                : "Press and hold to mark today’s delivery."
            content.categoryIdentifier = categoryID
            content.sound = .default
            var dc = DateComponents()
            dc.hour = hour
            dc.minute = minute
            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            center.add(UNNotificationRequest(identifier: requestID, content: content, trigger: trigger))
        }
    }
}
