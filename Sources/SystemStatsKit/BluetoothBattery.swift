import Foundation

/// Battery levels a Bluetooth device reports (percent). Headphones report left/right/case instead of one level.
public struct BluetoothBattery: Equatable, Sendable {
    public var main: Int?
    public var left: Int?
    public var right: Int?
    public var caseLevel: Int?

    public init(main: Int? = nil, left: Int? = nil, right: Int? = nil, caseLevel: Int? = nil) {
        self.main = main; self.left = left; self.right = right; self.caseLevel = caseLevel
    }

    public var isEmpty: Bool { main == nil && left == nil && right == nil && caseLevel == nil }

    /// "99%", "L 80% R 75%", "L 80%", or nil when nothing is reported. The case level is left out.
    public var text: String? {
        if let m = main { return "\(m)%" }
        switch (left, right) {
        case let (l?, r?): return l == r ? "\(l)%" : "L \(l)% R \(r)%"
        case let (l?, nil): return "L \(l)%"
        case let (nil, r?): return "R \(r)%"
        default: return caseLevel.map { "Case \($0)%" }
        }
    }

    /// The lowest earbud/device level, for colouring a low battery.
    public var lowest: Int? { [main, left, right].compactMap { $0 }.min() }

    /// Bluetooth addresses in one form: lowercase, dash-separated ("d0-c0-50-b9-db-91").
    public static func normalize(address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }

    /// Levels from `system_profiler SPBluetoothDataType -json`, keyed by normalized address.
    /// Reads every `device_batteryLevel*` key ("85%") of connected and not-connected devices.
    public static func parseSystemProfiler(_ data: Data) -> [String: BluetoothBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        var out: [String: BluetoothBattery] = [:]
        for section in sections {
            for key in ["device_connected", "device_not_connected"] {
                for entry in (section[key] as? [[String: Any]]) ?? [] {
                    for (_, value) in entry {
                        guard let d = value as? [String: Any], let addr = d["device_address"] as? String else { continue }
                        var b = BluetoothBattery()
                        for (k, v) in d where k.hasPrefix("device_batteryLevel") {
                            guard let s = v as? String, let n = Int(s.filter(\.isNumber)), (0...100).contains(n) else { continue }
                            let kind = k.dropFirst("device_batteryLevel".count).lowercased()
                            switch kind {
                            case "left": b.left = n
                            case "right": b.right = n
                            case "case": b.caseLevel = n
                            default: b.main = b.main ?? n   // "Main", "" and anything else
                            }
                        }
                        if !b.isEmpty { out[normalize(address: addr)] = b }
                    }
                }
            }
        }
        return out
    }
}
