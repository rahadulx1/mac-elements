@testable import SystemStatsKit

func smcTests() {
    test("smcParamStructIsEightyBytes") {
        expectEqual(MemoryLayout<SMCParam>.size, 80)
    }
    test("fourCC") {
        expectEqual(SMC.fourCC("PSTR"), 0x5053_5452)
    }
    test("decodeFloat") {
        let v = SMC.decode(type: "flt ", bytes: [243, 244, 159, 65])
        expect(abs((v ?? 0) - 19.9946) < 0.001, "got \(String(describing: v))")
    }
    test("decodeSp78") {
        expectEqual(SMC.decode(type: "sp78", bytes: [0x34, 0x80]), 52.5)
    }
    test("decodeUnknownTypeIsNil") {
        expectEqual(SMC.decode(type: "ch8*", bytes: [1, 2]), nil)
        expectEqual(SMC.decode(type: "flt ", bytes: [1, 2]), nil)
    }
    test("temperatureAverageIgnoresImplausibleReadings") {
        expectEqual(averageTemperature([50, 52, 0, 200, -5]), 51.0)
        expectEqual(averageTemperature([]), nil)
    }
}
