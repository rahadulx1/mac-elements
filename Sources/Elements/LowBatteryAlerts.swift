import AppKit
import SystemStatsKit
import UserNotifications

/// Notifies when a connected Bluetooth device's battery drops to the chosen level. Checks every few minutes
/// in the background (and on every refresh while a Bluetooth view is open); one alert per device per
/// discharge, re-armed once it is charged a little above the level.
@MainActor
final class LowBatteryAlerts: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = LowBatteryAlerts()
    static let thresholds = [10, 15, 20, 30]

    @Published private(set) var enabled: Bool
    @Published private(set) var threshold: Int
    /// The user turned notifications off for Elements in System Settings.
    @Published private(set) var notificationsDenied = false

    private enum Keys {
        static let enabled = "bluetooth.lowBatteryAlerts", threshold = "bluetooth.lowBatteryThreshold"
    }
    private let defaults = UserDefaults.standard
    private var timer: Timer?
    /// Devices already alerted for this discharge.
    private var alerted: Set<String> = []
    /// Set by `start()` at app launch; the screenshot tool never calls it, so it never alerts.
    private var started = false
    /// Notifications need a real app bundle; a bare `swift run` binary would crash in UNUserNotificationCenter.
    private let canNotify = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil

    private override init() {
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        let saved = defaults.integer(forKey: Keys.threshold)
        threshold = Self.thresholds.contains(saved) ? saved : 20
        super.init()
    }

    func start() {
        guard canNotify else { return }
        started = true
        UNUserNotificationCenter.current().delegate = self
        apply()
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        defaults.set(on, forKey: Keys.enabled)
        apply()
    }

    func setThreshold(_ level: Int) {
        guard Self.thresholds.contains(level), level != threshold else { return }
        threshold = level
        defaults.set(level, forKey: Keys.threshold)
        alerted = []
        BluetoothController.shared.refresh() // re-check now against the new level
    }

    private func apply() {
        guard started else { return }
        if enabled {
            requestPermission()
            if timer == nil {
                // Battery drains over hours: a check every 5 minutes is plenty and costs next to nothing.
                let t = Timer(timeInterval: 300, repeats: true) { _ in
                    MainActor.assumeIsolated { BluetoothController.shared.refreshInBackground() }
                }
                t.tolerance = 60
                RunLoop.main.add(t, forMode: .common)
                timer = t
            }
            BluetoothController.shared.refreshInBackground()
        } else {
            timer?.invalidate()
            timer = nil
            alerted = []
        }
    }

    private func requestPermission() {
        guard canNotify else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { if self.notificationsDenied == granted { self.notificationsDenied = !granted } }
            }
        }
    }

    /// Called by BluetoothController after every refresh.
    func check(_ devices: [BluetoothController.Device]) {
        guard enabled, started else { return }
        for d in devices {
            guard d.connected, let level = d.battery?.lowest else { continue }
            if level <= threshold {
                if alerted.insert(d.id).inserted { notify(d, level) }
            } else if level > threshold + 5 {
                alerted.remove(d.id)
            }
        }
    }

    private func notify(_ d: BluetoothController.Device, _ level: Int) {
        let content = UNMutableNotificationContent()
        content.title = "\(d.name) battery low"
        content.body = level <= 10 ? "\(d.battery?.text ?? "\(level)%") left. Charge it soon."
                                   : "\(d.battery?.text ?? "\(level)%") left."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "lowBattery.\(d.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Bluetooth page: shows what an alert looks like (and asks for permission if needed).
    func sendTest() {
        guard canNotify else { return }
        requestPermission()
        let content = UNMutableNotificationContent()
        content.title = "Low battery alerts are on"
        content.body = "You'll get one when a connected device reaches \(threshold)%."
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "lowBattery.test", content: content, trigger: nil))
    }

    func openNotificationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
    }

    // Show banners even while Elements counts as the active app (its window or panel is open).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
