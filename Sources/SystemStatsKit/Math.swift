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
