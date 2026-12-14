import Foundation

public enum Metric: String, CaseIterable, Codable, Sendable {
    case cpu, memory, temperature, power

    /// SF Symbol shown in the menu bar in place of a text label.
    public var symbolName: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .temperature: return "thermometer.medium"
        case .power: return "bolt.fill"
        }
    }

    public var title: String {
        switch self {
        case .cpu: return "CPU usage"
        case .memory: return "Memory used"
        case .temperature: return "Temperature"
        case .power: return "Power"
        }
    }
}

public struct SystemSnapshot: Equatable, Sendable {
    public var cpuPercent: Double?
    public var memoryUsedBytes: UInt64?
    public var memoryTotalBytes: UInt64?
    public var temperatureC: Double?
    public var powerWatts: Double?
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
        }
    }
}
