import Foundation

public enum Metric: String, CaseIterable, Codable, Sendable {
    case cpu, memory, temperature, power, network, storage

    /// SF Symbol shown in the menu bar in place of a text label.
    public var symbolName: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .temperature: return "thermometer.medium"
        case .power: return "bolt.fill"
        case .network: return "arrow.up.arrow.down"
        case .storage: return "internaldrive"
        }
    }

    public var title: String {
        switch self {
        case .cpu: return "CPU usage"
        case .memory: return "Memory used"
        case .temperature: return "Temperature"
        case .power: return "Power"
        case .network: return "Internet speed"
        case .storage: return "Free storage"
        }
    }
}

public struct SystemSnapshot: Equatable, Sendable {
    public var cpuPercent: Double?
    public var memoryUsedBytes: UInt64?
    public var memoryTotalBytes: UInt64?
    public var temperatureC: Double?
    public var powerWatts: Double?
    public var downloadBytesPerSec: Double?
    public var uploadBytesPerSec: Double?
    public var diskFreeBytes: UInt64?
    public var diskTotalBytes: UInt64?
    public init() {}
}

public enum StatsFormat {
    private static let gib = 1_073_741_824.0
    private static let dash = "—"

    /// Long form for the popover rows, e.g. "5.1 / 8.0 GB".
    public static func value(_ m: Metric, _ s: SystemSnapshot) -> String {
        switch m {
        case .cpu:
            return s.cpuPercent.map { "\(Int($0.rounded()))%" } ?? dash
        case .memory:
            guard let u = s.memoryUsedBytes, let t = s.memoryTotalBytes else { return dash }
            return String(format: "%.1f / %.1f GB", Double(u) / gib, Double(t) / gib)
        case .temperature:
            return s.temperatureC.map { "\(Int($0.rounded()))°C" } ?? dash
        case .power:
            return s.powerWatts.map { String(format: "%.1f W", $0) } ?? dash
        case .network:
            guard let d = s.downloadBytesPerSec, let u = s.uploadBytesPerSec else { return dash }
            return "↓ \(rate(d))  ↑ \(rate(u))"
        case .storage:
            guard let f = s.diskFreeBytes, let t = s.diskTotalBytes else { return dash }
            return "\(gb(f)) GB free of \(gb(t)) GB"
        }
    }

    /// Compact value for the menu bar, shown next to the metric's icon, e.g. "12%", "5.1G", "52°", "20W".
    public static func menuBarValue(_ m: Metric, _ s: SystemSnapshot) -> String {
        switch m {
        case .cpu:
            return s.cpuPercent.map { "\(Int($0.rounded()))%" } ?? dash
        case .memory:
            return s.memoryUsedBytes.map { String(format: "%.1fG", Double($0) / gib) } ?? dash
        case .temperature:
            return s.temperatureC.map { "\(Int($0.rounded()))°" } ?? dash
        case .power:
            guard let w = s.powerWatts else { return dash }
            return String(format: w >= 10 ? "%.0fW" : "%.1fW", w)
        case .network:
            guard let d = s.downloadBytesPerSec, let u = s.uploadBytesPerSec else { return dash }
            return "↓\(compactRate(d)) ↑\(compactRate(u))"
        case .storage:
            return s.diskFreeBytes.map { "\(gb($0))G" } ?? dash
        }
    }

    /// Two-line form for the stacked menu bar rendering.
    public static func menuBarNetworkLines(_ s: SystemSnapshot) -> (up: String, down: String) {
        (up: "↑" + (s.uploadBytesPerSec.map(compactRate) ?? dash),
         down: "↓" + (s.downloadBytesPerSec.map(compactRate) ?? dash))
    }

    /// Decimal (Finder) gigabytes, one decimal place under 10, e.g. "8.5", "212". A value that
    /// rounds to 10.0 is shown as "10".
    private static func gb(_ bytes: UInt64) -> String {
        number(Double(bytes) / 1e9, decimals: true).text
    }

    /// Rounds first: one decimal while the rounded value stays under 10, otherwise none.
    private static func number(_ v: Double, decimals: Bool) -> (text: String, value: Double) {
        let tenth = (v * 10).rounded() / 10
        if decimals && tenth < 10 { return (String(format: "%.1f", tenth), tenth) }
        let whole = v.rounded()
        return (String(format: "%.0f", whole), whole)
    }

    /// Scales to the largest unit that keeps the value at 1 or more; decimal units, one decimal under 10.
    /// Rounding happens before the unit is fixed, so 999.6 B/s is "1.0K", never "1000B".
    private static func scaled(_ bytesPerSec: Double, units: [String]) -> (String, String) {
        var v = max(0, bytesPerSec), i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        while true {
            let n = number(v, decimals: i > 0)
            if n.value >= 1000 && i < units.count - 1 { v /= 1000; i += 1; continue }
            return (n.text, units[i])
        }
    }

    /// Long form, e.g. "950 B/s", "2.4 MB/s", "120 KB/s".
    public static func rate(_ bytesPerSec: Double) -> String {
        let (n, u) = scaled(bytesPerSec, units: ["B", "KB", "MB", "GB"])
        return "\(n) \(u)/s"
    }

    /// Menu bar form, e.g. "999B", "8.0K", "2.4M".
    public static func compactRate(_ bytesPerSec: Double) -> String {
        let (n, u) = scaled(bytesPerSec, units: ["B", "K", "M", "G"])
        return n + u
    }
}
