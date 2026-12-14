@testable import SystemStatsKit

func formatTests() {
    var s = SystemSnapshot()
    s.cpuPercent = 12.4
    s.memoryUsedBytes = 5_500_000_000
    s.memoryTotalBytes = 8_589_934_592
    s.temperatureC = 51.6
    s.powerWatts = 19.99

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
    test("menuBarTextFollowsMetricOrderNotSelectionOrder") {
        expectEqual(StatsFormat.menuBarText([.power, .cpu], s), "CPU 12%  20W")
        expectEqual(StatsFormat.menuBarText([.memory, .temperature], s), "RAM 5.1G  52°C")
    }
    test("menuBarTextEmptySelectionIsEmpty") {
        expectEqual(StatsFormat.menuBarText([], s), "")
    }
    test("menuBarTextMissingValue") {
        expectEqual(StatsFormat.menuBarText([.cpu, .power], SystemSnapshot()), "CPU —  —W")
    }
    test("powerDecimalsOnlyUnderTen") {
        s.powerWatts = 7.26
        expectEqual(StatsFormat.menuBarText([.power], s), "7.3W")
    }
}
