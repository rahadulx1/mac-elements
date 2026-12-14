import Foundation
@testable import KeyRemapKit

func ruleStoreTests() {
    func tempURL() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("elements-tests-\(UUID().uuidString)")
        return dir.appendingPathComponent("keyboard-rules.json")
    }

    test("loadMissingFileReturnsDefaults") {
        let store = RuleStore(url: tempURL())
        expectEqual(store.load().rules.count, RuleSet.defaults.rules.count)
    }
    test("saveThenLoadRoundTrips") {
        let store = RuleStore(url: tempURL())
        var set = RuleSet.defaults
        set.rules[0].action = .lockScreen
        try store.save(set)
        expectEqual(store.load().rules, set.rules)
    }
    test("corruptFileFallsBackAndKeepsBackup") {
        let url = tempURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let store = RuleStore(url: url)
        expectEqual(store.load().rules.count, RuleSet.defaults.rules.count)
        let bak = url.appendingPathExtension("bak")
        expectEqual(try Data(contentsOf: bak), Data("not json".utf8))
        expectEqual(store.load().rules.count, RuleSet.defaults.rules.count)
    }
    test("defaultsHaveEjectAndAppleRules") {
        let rules = RuleSet.defaults.rules
        let eject = rules.filter { $0.source == .eject }
        expectEqual(eject.count, 1)
        expectEqual(eject.first?.action, .lockScreen)
        expectEqual(rules.filter { $0.scope == .apple }.count, 2)
        expectEqual(rules.count, 19)
    }

    test("uncompilableRulesFallBackToDefaults") {
        let url = tempURL()
        let store = RuleStore(url: url)
        let f1 = Rule(source: .key(HID.keyboard(0x3A)), action: .lockScreen, scope: .nonApple)
        try store.save(RuleSet(rules: [f1, f1]))
        expectEqual(store.load().rules.count, RuleSet.defaults.rules.count)
        expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("bak").path), "bad file kept as .bak")
    }
    test("updateRuleById") {
        var set = RuleSet.defaults
        let id = set.rules[2].id
        expect(set.updateRule(id) { $0.action = .disabled })
        expectEqual(set.rules[2].action, .disabled)
        let before = set
        expect(!set.updateRule(UUID()) { $0.action = .disabled })
        expectEqual(set, before)
    }
}
