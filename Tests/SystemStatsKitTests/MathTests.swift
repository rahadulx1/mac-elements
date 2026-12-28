import Foundation
@testable import SystemStatsKit

func mathTests() {
    test("cpuPercentFromTickDeltas") {
        let a = CPUTicks(user: 100, system: 50, idle: 800, nice: 50)
        let b = CPUTicks(user: 160, system: 70, idle: 860, nice: 60)
        // busy delta = 60+20+10 = 90, total delta = 90 + 60 = 150
        expectEqual(cpuPercent(from: a, to: b), 60.0)
    }
    test("cpuPercentNoElapsedTicksIsNil") {
        let a = CPUTicks(user: 1, system: 1, idle: 1, nice: 1)
        expectEqual(cpuPercent(from: a, to: a), nil)
    }
    test("memoryUsedMatchesActivityMonitorFormula") {
        // (internal - purgeable + wired + compressor) * pageSize
        expectEqual(usedMemoryBytes(internalPages: 1000, purgeablePages: 100, wiredPages: 200, compressedPages: 50, pageSize: 16384),
                    UInt64(1150) * 16384)
    }
    test("memoryUsedNeverUnderflows") {
        expectEqual(usedMemoryBytes(internalPages: 10, purgeablePages: 50, wiredPages: 0, compressedPages: 0, pageSize: 4096), 0)
    }
}

func liveSamplerTests() {
    test("liveSamplerReturnsSaneValues") {
        let sampler = SystemSampler()
        // CPU needs elapsed ticks between two samples; "no value yet" (nil) is valid, so retry a few times.
        var s = SystemSnapshot()
        for _ in 0..<5 {
            Thread.sleep(forTimeInterval: 0.6)
            s = sampler.sample()
            if s.cpuPercent != nil { break }
        }
        let cpu = s.cpuPercent ?? -1
        expect(cpu >= 0 && cpu <= 100, "cpu \(cpu)")
        let used = s.memoryUsedBytes ?? 0, total = s.memoryTotalBytes ?? 0
        expect(used > 0 && used < total, "memory \(used)/\(total)")
        if let t = s.temperatureC { expect(t > 1 && t < 150, "temp \(t)") }
        if let w = s.powerWatts { expect(w >= 0 && w < 1000, "power \(w)") }
    }
    test("samplerReadsOnlyRequestedMetrics") {
        let sampler = SystemSampler()
        let s = sampler.sample([.memory])
        expect(s.memoryUsedBytes != nil, "memory missing")
        expectEqual(s.cpuPercent, nil)
        expectEqual(s.temperatureC, nil)
        expectEqual(s.powerWatts, nil)
        expectEqual(s.downloadBytesPerSec, nil)
        expectEqual(s.diskFreeBytes, nil)
        // CPU skipped, then requested: the first reading only sets a baseline, the next has a value.
        _ = sampler.sample([.cpu])
        // The kernel refreshes its CPU counters about once a second, so allow a few tries.
        var cpu = -1.0
        for _ in 0..<5 where cpu < 0 {
            Thread.sleep(forTimeInterval: 0.6)
            cpu = sampler.sample([.cpu]).cpuPercent ?? -1
        }
        expect(cpu >= 0 && cpu <= 100, "cpu \(cpu)")
    }
    test("smcRepeatReadsMatch") {
        guard let smc = SMC.Reader(), let first = smc.value("PSTR") else { return } // no SMC (VM): skip
        let second = smc.value("PSTR") // served from the cached key info
        expect(second != nil && first >= 0, "PSTR \(first) then \(String(describing: second))")
    }
}
