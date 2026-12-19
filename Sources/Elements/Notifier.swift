import AppKit
import UserNotifications

/// Posts Elements' notifications (battery, heat, disk space, scheduled clean, updates). Clicking one can open
/// a page of the main window or a web page.
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    enum Action {
        case page(Page)
        case url(URL)
    }

    /// The user turned notifications off for Elements in System Settings.
    @Published private(set) var denied = false
    /// Set at app launch; never during the screenshot tool, so it can't post anything.
    private(set) var started = false
    /// Notifications need a real app bundle; a bare binary would crash in UNUserNotificationCenter.
    private let canNotify = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    private var asked = false

    func start() {
        guard canNotify else { return }
        started = true
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks once per launch (macOS shows the prompt only the first time).
    func requestPermission() {
        guard started, !asked else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { if self.denied == granted { self.denied = !granted } }
            }
        }
    }

    func post(id: String, title: String, body: String, action: Action? = nil) {
        guard started else { return }
        requestPermission()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        switch action {
        case .page(let p): content.userInfo = ["page": p.rawValue]
        case .url(let u): content.userInfo = ["url": u.absoluteString]
        case nil: break
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
    }

    // Show banners even while Elements counts as the active app (its window or panel is open).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let page = (info["page"] as? String).flatMap(Page.init(rawValue:))
        let url = (info["url"] as? String).flatMap(URL.init(string:))
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let page { WindowController.shared.show(page: page) }
                if let url { NSWorkspace.shared.open(url) }
            }
        }
        completionHandler()
    }
}
