@testable import SystemStatsKit

func networkTests() {
    test("interfaceFilter") {
        expect(includeInterface("en0", isUp: true, isLoopback: false))
        expect(!includeInterface("en0", isUp: false, isLoopback: false))
        expect(!includeInterface("lo0", isUp: true, isLoopback: true))
        for n in ["utun3", "bridge0", "awdl0", "llw0", "gif0", "stf0", "ap1"] {
            expect(!includeInterface(n, isUp: true, isLoopback: false), n)
        }
    }
    test("rateSumsInterfacesOverElapsedTime") {
        let a = ["en0": NetCounters(rx: 1_000, tx: 500), "en1": NetCounters(rx: 0, tx: 0)]
        let b = ["en0": NetCounters(rx: 5_000, tx: 1_500), "en1": NetCounters(rx: 2_000, tx: 0)]
        let r = networkRate(from: a, to: b, seconds: 2)!
        expectEqual(r.down, 3_000); expectEqual(r.up, 500)
    }
    test("counterGoingBackwardsCountsAsZero") {
        let r = networkRate(from: ["en0": NetCounters(rx: 9_000, tx: 9_000)],
                            to: ["en0": NetCounters(rx: 100, tx: 9_100)], seconds: 1)!
        expectEqual(r.down, 0); expectEqual(r.up, 100)
    }
    test("newInterfaceIgnoredUntilSecondSample") {
        let r = networkRate(from: [:], to: ["en5": NetCounters(rx: 10_000, tx: 0)], seconds: 1)!
        expectEqual(r.down, 0)
    }
    test("zeroElapsedIsNil") { expect(networkRate(from: [:], to: [:], seconds: 0) == nil) }
    test("readCountersLive") { expect(readInterfaceCounters() != nil) }
}
