import AppIntents
import SwiftData

/// "Hey Siri, milk not delivered in MilkBook" — also available in Shortcuts and on the Action button.
struct MarkNotDeliveredIntent: AppIntent {
    static var title: LocalizedStringResource = "Milk not delivered today"
    static var description = IntentDescription("Marks today’s milk as not delivered in MilkBook, so it isn’t billed.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        Actions.markMissed(.today, DataStore.container.mainContext)
        return .result(dialog: "Done. Today is marked as not delivered.")
    }
}

struct UndoNotDeliveredIntent: AppIntent {
    static var title: LocalizedStringResource = "Milk was delivered today"
    static var description = IntentDescription("Puts today back to delivered in MilkBook.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let ctx = DataStore.container.mainContext
        if SettingsStore.shared.data.autoDeliver {
            Actions.clearStatus(.today, ctx)
        } else {
            Actions.markDelivered(.today, ctx)
        }
        return .result(dialog: "Done. Today is marked as delivered.")
    }
}

struct MilkBookShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: MarkNotDeliveredIntent(),
            phrases: [
                "Milk not delivered in \(.applicationName)",
                "No milk today in \(.applicationName)"
            ],
            shortTitle: "No milk today",
            systemImageName: "xmark.circle"
        )
        AppShortcut(
            intent: UndoNotDeliveredIntent(),
            phrases: ["Milk delivered in \(.applicationName)"],
            shortTitle: "Milk delivered",
            systemImageName: "checkmark.circle"
        )
    }
}
