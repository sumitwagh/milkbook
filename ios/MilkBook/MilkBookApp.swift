import SwiftUI
import SwiftData
import UserNotifications

@main
struct MilkBookApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var settings = SettingsStore.shared
    @State private var toaster = Toaster()
    @State private var sync = SyncService.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(toaster)
                .environment(sync)
                .tint(.brand)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .modelContainer(DataStore.container)
    }
}

enum AppTab: Hashable { case home, calendar, payments, reports, settings }

struct RootView: View {
    @State private var tab: AppTab = .home
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab)
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            CalendarScreen()
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag(AppTab.calendar)
            PaymentsView()
                .tabItem { Label("Payments", systemImage: "indianrupeesign.circle") }
                .tag(AppTab.payments)
            ReportsView()
                .tabItem { Label("Reports", systemImage: "chart.bar.xaxis") }
                .tag(AppTab.reports)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .overlay(alignment: .bottom) {
            ToastView().padding(.bottom, 64)
        }
        .task {
            // Keep in step with the website while the app is open.
            while !Task.isCancelled {
                await SyncService.shared.sync()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: tab) { hideKeyboard() }
        .onChange(of: phase) {
            if phase == .active { Task { await SyncService.shared.sync() } }
        }
    }
}

/// Handles the daily reminder's "Milk not delivered" / "Delivered" buttons.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Reminders.registerCategory()
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        Task { @MainActor in
            let ctx = DataStore.container.mainContext
            if action == Reminders.notDeliveredAction {
                Actions.markMissed(.today, ctx)
            } else if action == Reminders.deliveredAction {
                if SettingsStore.shared.data.autoDeliver {
                    if Actions.fetch(YMD.today.key, ctx)?.status == "n" { Actions.clearStatus(.today, ctx) }
                } else {
                    Actions.markDelivered(.today, ctx)
                }
            }
            completionHandler()
        }
    }
}
