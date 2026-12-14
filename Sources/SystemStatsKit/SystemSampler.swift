import Foundation

/// Takes CPU / memory / temperature / power readings. Cheap enough to call every couple of seconds.
public final class SystemSampler {
    // CPU die sensors: Apple Silicon "Tp.." performance/efficiency cores, Intel "TC0.." package/die.
    private static let temperatureKeys = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0b", "Tp0f", "Tp0j", "Tp0n", "Tp0r", "Tp0v", "Tp0z",
                                          "Tp0T", "TC0P", "TC0D", "TC0E", "TC0F", "TC0H", "TC0p"]
    private let smc = SMC.Reader()
    private var previousTicks = SystemSampler.cpuTicks()
    private var availableTemperatureKeys: [String]?

    public init() {}

    public func sample() -> SystemSnapshot {
        var s = SystemSnapshot()
        if let now = Self.cpuTicks() {
            if let prev = previousTicks { s.cpuPercent = cpuPercent(from: prev, to: now) }
            previousTicks = now
        }
        if let used = Self.memoryUsed() {
            s.memoryUsedBytes = used
            s.memoryTotalBytes = ProcessInfo.processInfo.physicalMemory
        }
        if let smc {
            if availableTemperatureKeys == nil {
                availableTemperatureKeys = Self.temperatureKeys.filter { smc.value($0) != nil }
            }
            s.temperatureC = averageTemperature((availableTemperatureKeys ?? []).compactMap { smc.value($0) })
            if let w = smc.value("PSTR"), w >= 0 { s.powerWatts = w }
        }
        return s
    }

    private static func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }
        return CPUTicks(user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1),
                        idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3))
    }

    private static func memoryUsed() -> UInt64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }
        return usedMemoryBytes(internalPages: UInt64(stats.internal_page_count), purgeablePages: UInt64(stats.purgeable_count),
                               wiredPages: UInt64(stats.wire_count), compressedPages: UInt64(stats.compressor_page_count),
                               pageSize: UInt64(vm_kernel_page_size))
    }
}
