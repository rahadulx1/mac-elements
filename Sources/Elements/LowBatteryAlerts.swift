import AppKit
import SystemStatsKit

/// Notifies when a connected Bluetooth device's battery drops to the chosen level. Checks every few minutes
/// in the background (and on every refresh while a Bluetooth view is open); one alert per device per
/// discharge, re-armed once it is charged a little above the level.
@MainActor
final class LowBatteryAlerts: ObservableObject {
    static let shared = LowBatteryAlerts()
    static let thresholds = [10, 15, 20, 30]

    @Published private(set) var enabled: Bool
    @Published private(set) var threshold: Int

    private enum Keys {
        static let enabled = "bluetooth.lowBatteryAlerts", threshold = "bluetooth.lowBatteryThreshold"
    }
    private let defaults = UserDefaults.standard
    /// Devices already alerted for this discharge.
    private var alerted: Set<String> = []

    private init() {
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        let saved = defaults.integer(forKey: Keys.threshold)
        threshold = Self.thresholds.contains(saved) ? saved : 20
    }

    func start() {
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
        guard Notifier.shared.started else { return }
        if enabled { Notifier.shared.requestPermission() } else { alerted = [] }
        BluetoothController.shared.updateBackgroundTimer()
    }

    /// Called by BluetoothController after every refresh.
    func check(_ devices: [BluetoothController.Device]) {
        guard enabled, Notifier.shared.started else { return }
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
        let left = d.battery?.text ?? "\(level)%"
        Notifier.shared.post(id: "lowBattery.\(d.id)", title: "\(d.name) battery low",
                             body: level <= 10 ? "\(left) left. Charge it soon." : "\(left) left.", action: .page(.bluetooth))
    }

    /// Bluetooth page: shows what an alert looks like (and asks for permission if needed).
    func sendTest() {
        Notifier.shared.post(id: "lowBattery.test", title: "Low battery alerts are on",
                             body: "You'll get one when a connected device reaches \(threshold)%.")
    }
}
