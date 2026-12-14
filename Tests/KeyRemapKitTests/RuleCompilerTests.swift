@testable import KeyRemapKit

func ruleCompilerTests() {
    func k(_ u: UInt64) -> HIDUsage { HID.keyboard(u) }
    func c(_ u: UInt64) -> HIDUsage { HID.consumer(u) }
    func pair(_ s: HIDUsage, _ d: HIDUsage) -> KeyPair { KeyPair(src: s, dst: d) }
    func rule(_ code: UInt64, _ action: KeyAction, _ scope: DeviceScope = .nonApple) -> Rule {
        Rule(source: .key(k(code)), action: action, scope: scope)
    }

    test("defaultsMatchMakeMagic") {
        let out = try compile(RuleSet.defaults.rules)
        expectEqual(out.nonApple, [
            pair(k(0xE3), k(0xE2)), pair(k(0xE2), k(0xE3)), pair(k(0xE7), k(0xE6)), pair(k(0xE6), k(0xE7)),
            pair(k(0x3A), k(0x68)), pair(k(0x3B), k(0x45)), pair(k(0x3C), k(0x69)), pair(k(0x3D), k(0x6A)),
            pair(k(0x3E), k(0x6B)), pair(k(0x3F), k(0x6C)),
            pair(k(0x40), c(0xB6)), pair(k(0x41), c(0xCD)), pair(k(0x42), c(0xB5)),
            pair(k(0x43), c(0xE2)), pair(k(0x44), c(0xEA)), pair(k(0x45), c(0xE9)),
        ])
        expectEqual(out.apple, [pair(k(0x3E), k(0x6B)), pair(k(0x3F), k(0x6C))])
        expectEqual(out.triggers, [
            105: .lockScreen, 107: .missionControl, 113: .launchpad,
            106: .combo(keyCode: 0x0F, modifiers: [.command]),
            64: .combo(keyCode: 0x15, modifiers: [.command, .shift]),
        ])
        expectEqual(out.eject, .lockScreen)
    }
    test("duplicateSourceRejected") {
        var threw = false
        do { _ = try compile([rule(0x3A, .lockScreen), rule(0x3A, .missionControl)]) }
        catch { threw = true; expectEqual(error as? CompileError, .duplicateSource(.key(k(0x3A)))) }
        expect(threw, "expected a throw")
    }
    test("sameKeyInDifferentScopesIsFine") {
        _ = try compile([rule(0x3A, .lockScreen), rule(0x3A, .lockScreen, .apple)])
    }
    test("allScopeOverlapsOtherScopes") {
        var threw = false
        do { _ = try compile([rule(0x3A, .lockScreen, .all), rule(0x3A, .missionControl, .nonApple)]) }
        catch { threw = true; expectEqual(error as? CompileError, .duplicateSource(.key(k(0x3A)))) }
        expect(threw, "expected a throw")
    }
    test("triggerPoolExhausted") {
        func combo(_ i: Int) -> KeyAction { .combo(keyCode: UInt16(i), modifiers: [.command]) }
        let nine = (0..<9).map { rule(0x04 + UInt64($0), combo($0)) }
        var threw = false
        do { _ = try compile(nine) }
        catch { threw = true; expectEqual(error as? CompileError, .tooManyTriggeredActions(max: 8)) }
        expect(threw, "expected a throw")
        // Eight distinct actions, plus a ninth rule that reuses one of them, still fits.
        let eight = (0..<8).map { rule(0x04 + UInt64($0), combo($0)) } + [rule(0x20, combo(0))]
        expectEqual(try compile(eight).triggers.count, 8)
    }
    test("ejectRules") {
        var threw = false
        do { _ = try compile([Rule(source: .eject, action: .key(k(0x04)), scope: .all)]) }
        catch { threw = true; expectEqual(error as? CompileError, .invalidEjectAction) }
        expect(threw, "expected invalidEjectAction")
        threw = false
        let e = Rule(source: .eject, action: .lockScreen, scope: .all)
        do { _ = try compile([e, e]) }
        catch { threw = true; expectEqual(error as? CompileError, .duplicateEject) }
        expect(threw, "expected duplicateEject")
    }
    test("selfMappingSkipped") {
        expectEqual(try compile([rule(0x04, .key(k(0x04)))]).nonApple, [])
    }

    test("triggerKeysAreReserved") {
        var threw = false
        do { _ = try compile([rule(0x39, .key(k(0x68)))]) }   // Caps Lock -> F13 would fire Lock screen
        catch { threw = true; expectEqual(error as? CompileError, .reservedTriggerKey) }
        expect(threw, "key -> F13 must be rejected")
        threw = false
        do { _ = try compile([rule(0x04, .combo(keyCode: 105, modifiers: []))]) } // would re-trigger our own tap
        catch { threw = true; expectEqual(error as? CompileError, .reservedTriggerKey) }
        expect(threw, "combo with a trigger key code must be rejected")
    }
}
