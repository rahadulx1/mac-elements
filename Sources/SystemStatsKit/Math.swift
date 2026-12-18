public struct CPUTicks: Equatable, Sendable {
    public var user: UInt64, system: UInt64, idle: UInt64, nice: UInt64
    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
}

/// Share of non-idle ticks between two samples, 0...100; nil when no time has passed.
public func cpuPercent(from a: CPUTicks, to b: CPUTicks) -> Double? {
    func d(_ x: UInt64, _ y: UInt64) -> UInt64 { x >= y ? x - y : 0 }
    let busy = d(b.user, a.user) + d(b.system, a.system) + d(b.nice, a.nice)
    let total = busy + d(b.idle, a.idle)
    return total == 0 ? nil : Double(busy) / Double(total) * 100
}

/// Activity Monitor's "Memory Used": app memory (internal - purgeable) + wired + compressed.
public func usedMemoryBytes(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64,
                            compressedPages: UInt64, pageSize: UInt64) -> UInt64 {
    let app = internalPages >= purgeablePages ? internalPages - purgeablePages : 0
    return (app + wiredPages + compressedPages) * pageSize
}

/// Mean of plausible sensor readings (1...150 °C); nil when none are plausible.
public func averageTemperature(_ values: [Double]) -> Double? {
    let ok = values.filter { $0 >= 1 && $0 <= 150 }
    return ok.isEmpty ? nil : ok.reduce(0, +) / Double(ok.count)
}

public struct NetCounters: Equatable, Sendable {
    public var rx: UInt64, tx: UInt64
    public init(rx: UInt64, tx: UInt64) { self.rx = rx; self.tx = tx }
}

/// Physical, up, non-loopback interfaces only: skips tunnels, bridges, AWDL and other virtual links.
public func includeInterface(_ name: String, isUp: Bool, isLoopback: Bool) -> Bool {
    guard isUp, !isLoopback else { return false }
    return !["utun", "bridge", "awdl", "llw", "gif", "stf", "ap", "lo"].contains { name.hasPrefix($0) }
}

/// Bytes per second summed over interfaces present in both samples; a counter that went backwards counts as 0.
/// nil when no time has passed.
public func networkRate(from a: [String: NetCounters], to b: [String: NetCounters],
                        seconds: Double) -> (down: Double, up: Double)? {
    guard seconds > 0 else { return nil }
    func d(_ x: UInt64, _ y: UInt64) -> UInt64 { x >= y ? x - y : 0 }
    var down: UInt64 = 0, up: UInt64 = 0
    for (name, now) in b {
        guard let prev = a[name] else { continue }
        down += d(now.rx, prev.rx)
        up += d(now.tx, prev.tx)
    }
    return (Double(down) / seconds, Double(up) / seconds)
}
