@testable import SystemStatsKit

func formatTests() {
    var s = SystemSnapshot()
    s.cpuPercent = 12.4
    s.memoryUsedBytes = 5_500_000_000
    s.memoryTotalBytes = 8_589_934_592
    s.temperatureC = 51.6
    s.powerWatts = 19.99
    s.downloadBytesPerSec = 2_400_000
    s.uploadBytesPerSec = 120_000
    s.diskFreeBytes = 212_000_000_000
    s.diskTotalBytes = 494_000_000_000

    test("detailValues") {
        expectEqual(StatsFormat.value(.cpu, s), "12%")
        expectEqual(StatsFormat.value(.memory, s), "5.1 / 8.0 GB")
        expectEqual(StatsFormat.value(.temperature, s), "52°C")
        expectEqual(StatsFormat.value(.power, s), "20.0 W")
    }
    test("missingValuesShowDash") {
        let empty = SystemSnapshot()
        for m in Metric.allCases { expectEqual(StatsFormat.value(m, empty), "—") }
    }
    test("menuBarValuesAreCompact") {
        expectEqual(StatsFormat.menuBarValue(.cpu, s), "12%")
        expectEqual(StatsFormat.menuBarValue(.memory, s), "5.1G")
        expectEqual(StatsFormat.menuBarValue(.temperature, s), "52°")
        expectEqual(StatsFormat.menuBarValue(.power, s), "20W")
    }
    test("menuBarValueMissingIsDash") {
        for m in Metric.allCases { expectEqual(StatsFormat.menuBarValue(m, SystemSnapshot()), "—") }
    }
    test("powerDecimalsOnlyUnderTen") {
        s.powerWatts = 7.26
        expectEqual(StatsFormat.menuBarValue(.power, s), "7.3W")
    }
    test("everyMetricHasItsOwnIcon") {
        let names = Metric.allCases.map(\.symbolName)
        expect(names.allSatisfy { !$0.isEmpty })
        expectEqual(Set(names).count, Metric.allCases.count)
    }
    test("networkAndStorageFormats") {
        expectEqual(StatsFormat.value(.network, s), "↓ 2.4 MB/s  ↑ 120 KB/s")
        expectEqual(StatsFormat.value(.storage, s), "212 GB free of 494 GB")
        expectEqual(StatsFormat.menuBarValue(.network, s), "↓2.4M ↑120K")
        expectEqual(StatsFormat.menuBarValue(.storage, s), "212G")
        expectEqual(StatsFormat.rate(0), "0 B/s"); expectEqual(StatsFormat.rate(950), "950 B/s")
        expectEqual(StatsFormat.rate(12_345_678), "12 MB/s"); expectEqual(StatsFormat.rate(1_500_000_000), "1.5 GB/s")
        expectEqual(StatsFormat.compactRate(999), "999B"); expectEqual(StatsFormat.compactRate(8_000), "8.0K")
        let lines = StatsFormat.menuBarNetworkLines(s); expectEqual(lines.up, "↑120K"); expectEqual(lines.down, "↓2.4M")
        var t = s
        t.diskFreeBytes = 8_540_000_000; expectEqual(StatsFormat.menuBarValue(.storage, t), "8.5G")
    }
    test("roundingStepsUpAndDropsTrailingDecimal") {
        expectEqual(StatsFormat.compactRate(999.6), "1.0K"); expectEqual(StatsFormat.rate(999.6), "1.0 KB/s")
        expectEqual(StatsFormat.compactRate(9_960_000), "10M"); expectEqual(StatsFormat.rate(9_960_000), "10 MB/s")
        expectEqual(StatsFormat.compactRate(999_600), "1.0M"); expectEqual(StatsFormat.compactRate(999_400), "999K")
        expectEqual(StatsFormat.compactRate(9_940_000), "9.9M")
        var t = s
        t.diskFreeBytes = 9_960_000_000; expectEqual(StatsFormat.menuBarValue(.storage, t), "10G")
        expectEqual(StatsFormat.value(.storage, t), "10 GB free of 494 GB")
    }
}
