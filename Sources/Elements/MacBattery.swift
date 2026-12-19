import Foundation
import IOKit
import IOKit.ps

/// The Mac's own battery (MacBooks): charge, charging state, time left, health and cycles. nil on desktops.
struct MacBattery: Equatable {
    var percent: Int
    var charging: Bool
    var onAC: Bool
    /// Minutes to empty (on battery) or to full (charging), when macOS has an estimate.
    var minutesLeft: Int?
    /// Full-charge capacity as a percent of the design capacity.
    var health: Int?
    var cycles: Int?

    static func read() -> MacBattery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let onAC = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            let minutes = (d[key] as? Int).flatMap { $0 > 0 ? $0 : nil }
            var b = MacBattery(percent: cur * 100 / max, charging: charging, onAC: onAC, minutesLeft: minutes)
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != 0 {
                defer { IOObjectRelease(service) }
                func prop(_ k: String) -> Int? {
                    IORegistryEntryCreateCFProperty(service, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
                }
                b.cycles = prop("CycleCount")
                if let full = prop("AppleRawMaxCapacity") ?? prop("NominalChargeCapacity"), let design = prop("DesignCapacity"), design > 0 {
                    b.health = min(100, full * 100 / design)
                }
            }
            return b
        }
        return nil
    }

    var summary: String {
        var parts = ["\(percent)%"]
        if charging { parts.append("charging") } else if onAC { parts.append("on power") }
        if let m = minutesLeft { parts.append(String(format: "%d:%02d %@", m / 60, m % 60, charging ? "to full" : "left")) }
        return parts.joined(separator: " · ")
    }
}
