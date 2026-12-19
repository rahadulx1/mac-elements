import Foundation
import SystemStatsKit

/// Notifications for a Mac that stays busy or hot for minutes, and for low free disk space. Fed by
/// StatsController's readings; when nothing else needs stats it samples only what the alerts use, every 30 s.
@MainActor
final class SystemAlerts: ObservableObject {
    static let shared = SystemAlerts()
    static let diskThresholds: [Int] = [5, 10, 20, 50] // GB

    @Published private(set) var cpuAlert: Bool
    @Published private(set) var heatAlert: Bool
    @Published private(set) var diskAlert: Bool
    @Published private(set) var diskThresholdGB: Int

    /// CPU above 90% (or temperature above 95 °C) this long before alerting.
    private let sustain: TimeInterval = 180
    private var cpuSince: Date?, heatSince: Date?
    private var cpuAlerted = false, heatAlerted = false, diskAlerted = false
    private let defaults = UserDefaults.standard

    private init() {
        cpuAlert = defaults.object(forKey: "alerts.cpu") as? Bool ?? false
        heatAlert = defaults.object(forKey: "alerts.heat") as? Bool ?? true
        diskAlert = defaults.object(forKey: "alerts.disk") as? Bool ?? true
        let saved = defaults.integer(forKey: "alerts.diskGB")
        diskThresholdGB = Self.diskThresholds.contains(saved) ? saved : 10
    }

    /// Metrics the alerts need read.
    var metrics: Set<Metric> {
        var m = Set<Metric>()
        if cpuAlert { m.insert(.cpu) }
        if heatAlert { m.insert(.temperature) }
        if diskAlert { m.insert(.storage) }
        return Notifier.shared.started ? m : []
    }

    func setCPU(_ on: Bool) { cpuAlert = on; defaults.set(on, forKey: "alerts.cpu"); changed() }
    func setHeat(_ on: Bool) { heatAlert = on; defaults.set(on, forKey: "alerts.heat"); changed() }
    func setDisk(_ on: Bool) { diskAlert = on; defaults.set(on, forKey: "alerts.disk"); changed() }
    func setDiskThreshold(_ gb: Int) {
        guard Self.diskThresholds.contains(gb) else { return }
        diskThresholdGB = gb
        defaults.set(gb, forKey: "alerts.diskGB")
        diskAlerted = false
    }

    private func changed() {
        if cpuAlert || heatAlert || diskAlert { Notifier.shared.requestPermission() }
        StatsController.shared.alertsChanged()
    }

    /// Called with every reading.
    func observe(_ s: SystemSnapshot) {
        guard Notifier.shared.started else { return }
        let now = Date()
        if cpuAlert, let cpu = s.cpuPercent {
            if cpu >= 90 {
                if cpuSince == nil { cpuSince = now }
                if !cpuAlerted, now.timeIntervalSince(cpuSince!) >= sustain {
                    cpuAlerted = true
                    DispatchQueue.global(qos: .utility).async {
                        let top = TopApps.busiest()
                        DispatchQueue.main.async { MainActor.assumeIsolated {
                            let body = top.map { "\($0.name) is using \(Int($0.cpu.rounded()))% CPU. Open the panel to quit it." }
                                ?? "The CPU has been above 90% for 3 minutes."
                            Notifier.shared.post(id: "alert.cpu", title: "Your Mac is busy", body: body)
                        } }
                    }
                }
            } else if cpu < 60 { cpuSince = nil; cpuAlerted = false }
        }
        if heatAlert, let t = s.temperatureC {
            if t >= 95 {
                if heatSince == nil { heatSince = now }
                if !heatAlerted, now.timeIntervalSince(heatSince!) >= 120 {
                    heatAlerted = true
                    Notifier.shared.post(id: "alert.heat", title: "Your Mac is running hot",
                                         body: "The CPU has been at \(Int(t.rounded()))°C for 2 minutes. Check for a busy app or blocked vents.")
                }
            } else if t < 85 { heatSince = nil; heatAlerted = false }
        }
        if diskAlert, let free = s.diskFreeBytes {
            let limit = UInt64(diskThresholdGB) * 1_000_000_000
            if free < limit, !diskAlerted {
                diskAlerted = true
                Notifier.shared.post(id: "alert.disk", title: "Low disk space",
                                     body: "\(free / 1_000_000_000) GB free. Click to clean junk with Elements.",
                                     action: .page(.cleaner))
            } else if free > limit + 2_000_000_000 {
                diskAlerted = false
            }
        }
    }
}
