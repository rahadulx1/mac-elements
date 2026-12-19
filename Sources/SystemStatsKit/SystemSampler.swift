import Foundation

/// Takes CPU / memory / temperature / power readings. Cheap enough to call every couple of seconds.
public final class SystemSampler {
    // CPU die sensors: Apple Silicon "Tp.." performance/efficiency cores, Intel "TC0.." package/die.
    private static let temperatureKeys = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0b", "Tp0f", "Tp0j", "Tp0n", "Tp0r", "Tp0v", "Tp0z",
                                          "Tp0T", "TC0P", "TC0D", "TC0E", "TC0F", "TC0H", "TC0p"]
    private let smc = SMC.Reader()
    private var previousTicks = SystemSampler.cpuTicks()
    private var availableTemperatureKeys: [String]?
    private var previousNet: (counters: [String: NetCounters], at: DispatchTime)? = SystemSampler.netNow()
    private var lastRate: (down: Double, up: Double)?
    private var lastDisk: (free: UInt64, total: UInt64)?
    private var lastDiskRead: DispatchTime?
    private var storageDirty = false
    private static let storageInterval: UInt64 = 30_000_000_000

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
        if let now = Self.netNow() {
            if let prev = previousNet {
                let secs = Double(now.at.uptimeNanoseconds &- prev.at.uptimeNanoseconds) / 1e9
                if let r = networkRate(from: prev.counters, to: now.counters, seconds: secs) { lastRate = r }
            }
            previousNet = now
        }
        s.downloadBytesPerSec = lastRate?.down
        s.uploadBytesPerSec = lastRate?.up
        refreshDiskIfDue()
        s.diskFreeBytes = lastDisk?.free
        s.diskTotalBytes = lastDisk?.total
        return s
    }

    /// Makes the next `sample()` re-read free storage instead of waiting out the 30 s cadence.
    public func forceStorageRefresh() { storageDirty = true }

    private func refreshDiskIfDue() {
        let now = DispatchTime.now()
        if !storageDirty, let last = lastDiskRead, now.uptimeNanoseconds &- last.uptimeNanoseconds < Self.storageInterval { return }
        storageDirty = false
        lastDiskRead = now
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity else { return }
        lastDisk = (UInt64(max(0, free)), UInt64(max(0, total)))
    }

    private static func netNow() -> (counters: [String: NetCounters], at: DispatchTime)? {
        readInterfaceCounters().map { ($0, DispatchTime.now()) }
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

    /// Free physical memory right now (free pages × page size), for "memory freed" by a purge.
    public static func freeMemoryBytes() -> UInt64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }
        return UInt64(stats.free_count) * UInt64(vm_kernel_page_size)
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
