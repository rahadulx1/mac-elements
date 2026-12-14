import CoreGraphics
@testable import KeyRemapKit

func actionRunnerTests() {
    test("ejectDown") {
        let r = decodeSystemDefinedKey(data1: (14 << 16) | (0xA << 8))
        expectEqual(r.keyCode, 14)
        expectEqual(r.isDown, true)
        expectEqual(r.isRepeat, false)
    }
    test("ejectUp") {
        expectEqual(decodeSystemDefinedKey(data1: (14 << 16) | (0xB << 8)).isDown, false)
    }
    test("repeatFlag") {
        expectEqual(decodeSystemDefinedKey(data1: (14 << 16) | (0xA << 8) | 1).isRepeat, true)
    }
    test("modifiersMatchCGEventFlags") {
        expectEqual(Modifiers.command.rawValue, CGEventFlags.maskCommand.rawValue)
        expectEqual(Modifiers.shift.rawValue, CGEventFlags.maskShift.rawValue)
        expectEqual(Modifiers.control.rawValue, CGEventFlags.maskControl.rawValue)
        expectEqual(Modifiers.option.rawValue, CGEventFlags.maskAlternate.rawValue)
    }
}
