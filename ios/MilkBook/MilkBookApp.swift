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
    @Environment(SyncService.self) private var sync
    @Environment(Toaster.self) private var toaster
    @Environment(SettingsStore.self) private var store
    @AppStorage("milkbook.onboarded") private var onboarded = false
    @State private var showOnboarding = false

    var body: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab)
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            CalendarScreen()
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag(AppTab.calendar)
            PaymentsView()
                .tabItem { Label("Payments", systemImage: Money.sfSymbol + ".circle") }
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
            // Live updates arrive instantly over a realtime connection; this is a slow safety net.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                await SyncService.shared.sync()
            }
        }
        .onAppear {
            // First launch only: existing users (a milkman name set, or signed in) skip the welcome.
            if !onboarded {
                if !store.data.name.isEmpty || sync.isSignedIn { onboarded = true } else { showOnboarding = true }
            }
        }
        .fullScreenCover(isPresented: $showOnboarding) { OnboardingFlow() }
        .onChange(of: tab) { hideKeyboard() }
        .onChange(of: phase) {
            if phase == .active { SyncService.shared.appBecameActive() }
            if phase == .background { SyncService.shared.appWentToBackground() }
        }
        .onChange(of: sync.noticeSeq) {
            if let n = sync.notice { toaster.show(n) }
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
