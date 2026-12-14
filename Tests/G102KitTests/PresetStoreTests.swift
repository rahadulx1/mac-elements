import Foundation
@testable import G102Kit

func presetStoreTests() {
    func freshDefaults() -> UserDefaults {
        let name = "g102.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }
    var purple = LightingState.default
    purple.zoneColors = [RGB(r: 128, g: 0, b: 255)]

    test("freshStoreUsesDefault") {
        let s = PresetStore(defaults: freshDefaults())
        expectEqual(s.current, .default)
        expect(s.presets.isEmpty)
        expect(s.lastOnState == nil)
    }
    test("persistsAcrossInstances") {
        let d = freshDefaults()
        let s = PresetStore(defaults: d)
        s.current = purple
        s.lastOnState = purple
        let p = s.save(name: "Purple")
        let again = PresetStore(defaults: d)
        expectEqual(again.current, purple)
        expectEqual(again.lastOnState, purple)
        expectEqual(again.presets, [p])
    }
    test("saveWithExistingNameReplaces") {
        let s = PresetStore(defaults: freshDefaults())
        _ = s.save(name: "Mine")
        s.current = purple
        _ = s.save(name: " Mine ")
        expectEqual(s.presets.count, 1)
        expectEqual(s.presets[0].state, purple)
    }
    test("blankNameGetsNumbered") {
        let s = PresetStore(defaults: freshDefaults())
        expectEqual(s.save(name: "  ").name, "Preset 1")
        expectEqual(s.save(name: "").name, "Preset 2")
    }
    test("deleteRemoves") {
        let s = PresetStore(defaults: freshDefaults())
        let p = s.save(name: "A")
        s.delete(p.id)
        expect(s.presets.isEmpty)
    }
    test("applySetsCurrent") {
        let s = PresetStore(defaults: freshDefaults())
        s.current = purple
        let p = s.save(name: "P")
        s.current = .default
        s.apply(p.id)
        expectEqual(s.current, purple)
    }
    test("corruptDataFallsBackToDefault") {
        let d = freshDefaults()
        d.set(Data("nope".utf8), forKey: "current")
        expectEqual(PresetStore(defaults: d).current, .default)
    }
}
