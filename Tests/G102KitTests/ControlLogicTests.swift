import Foundation
@testable import G102Kit

func controlLogicTests() {
    func freshDefaults() -> UserDefaults {
        let name = "g102.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }
    var breathing = LightingState.default
    breathing.mode = .breathing

    test("offRemembersPreviousLook") {
        let s = PresetStore(defaults: freshDefaults())
        s.current = breathing
        s.setOff(true)
        expectEqual(s.current.mode, .off)
        s.setOff(false)
        expectEqual(s.current, breathing)
    }
    test("offTwiceKeepsOriginalLook") {
        let s = PresetStore(defaults: freshDefaults())
        s.current = breathing
        s.setOff(true)
        s.setOff(true)
        s.setOff(false)
        expectEqual(s.current, breathing)
    }
    test("onAfterZeroBrightnessIsVisible") {
        let s = PresetStore(defaults: freshDefaults())
        var dark = breathing
        dark.brightness = 0
        s.current = dark
        s.setOff(true)
        s.setOff(false)
        expectEqual(s.current.mode, .breathing)
        expectEqual(s.current.brightness, LightingState.default.brightness)
    }
    test("onWithoutHistoryUsesDefault") {
        let s = PresetStore(defaults: freshDefaults())
        s.current.mode = .off
        s.setOff(false)
        expectEqual(s.current, .default)
    }

    func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }
    test("coalescerSendsLatestValueOnce") {
        var sent: [Int] = []
        let c = Coalescer<Int>(interval: 0.05) { sent.append($0) }
        for i in 1...20 { c.submit(i) }
        pump(0.2)
        expectEqual(sent.first, 1)          // leading edge is immediate
        expectEqual(sent.last, 20)          // final value always lands
        expect(sent.count <= 3, "sent \(sent.count) writes")
    }
    test("coalescerSpacedSubmitsAllSend") {
        var sent: [Int] = []
        let c = Coalescer<Int>(interval: 0.03) { sent.append($0) }
        c.submit(1); pump(0.1); c.submit(2); pump(0.1)
        expectEqual(sent, [1, 2])
    }
}
