import SwiftUI
import BackgroundTasks
import UserNotifications
import WidgetKit

// Delegate that allows notifications to show as banners even when app is foregrounded
class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Show banner + play sound even when the app is open (mirrors Android behavior)
        completionHandler([.banner, .sound, .badge])
    }

    func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }
}

@main
struct SatScreamApp: App {
    @StateObject private var viewModel = BitcoinViewModel()
    @AppStorage("WELCOME_SHOWN") private var welcomeShown = false
    @Environment(\.scenePhase) private var scenePhase

    private static let refreshTaskID = "com.peerloomllc.satscream.pricerefresh"

    // Hold a strong reference so the delegate isn't deallocated
    private let notificationDelegate = NotificationDelegate()

    init() {
        // Set delegate before anything else so no notifications are missed
        UNUserNotificationCenter.current().delegate = notificationDelegate

        // Register background refresh task
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.refreshTaskID,
            using: nil
        ) { task in
            Self.refreshPrice(task)
        }
    }

    /// Asks iOS for a background price check when an alert is set. iOS decides when it runs.
    private static func scheduleRefresh() {
        guard let defaults = UserDefaults(suiteName: Prefs.suite),
              defaults.float(forKey: Prefs.pumpTarget) > 0 || defaults.float(forKey: Prefs.dumpTarget) > 0
        else { return }

        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            NSLog("[SatScream] background refresh not scheduled: \(error.localizedDescription)")
        }
    }

    private static func refreshPrice(_ task: BGTask) {
        scheduleRefresh()
        let work = Task {
            let price = await PriceFetcher.fetch()
            if let price {
                await PriceAlerts.handleBackgroundPrice(price)
                WidgetCenter.shared.reloadAllTimelines()
            }
            task.setTaskCompleted(success: price != nil)
        }
        task.expirationHandler = { work.cancel() }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if welcomeShown {
                    MainView()
                    .environmentObject(viewModel)
                } else {
                    WelcomeView()
                    .environmentObject(viewModel)
                }
            }
            .preferredColorScheme(viewModel.isDarkMode ? .dark : .light)
            .onAppear {
                UNUserNotificationCenter.current().requestAuthorization(
                    options: [.alert, .sound, .badge]
                ) { _, _ in }
            }
            .onChange(of: scenePhase) { phase in
                // In the background only the scheduled refresh checks alerts
                if phase == .background {
                    viewModel.stopTimer()
                    Self.scheduleRefresh()
                } else if phase == .active {
                    viewModel.startPriceTimer()
                }
            }
        }
    }
}
