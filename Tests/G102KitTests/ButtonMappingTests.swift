import Foundation
@testable import G102Kit

func buttonMappingTests() {
    func freshDefaults() -> UserDefaults {
        let name = "g102.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    test("cgButtonNumbers") {
        expectEqual(MouseButton.middle.cgButtonNumber, 2)
        expectEqual(MouseButton.back.cgButtonNumber, 3)
        expectEqual(MouseButton.forward.cgButtonNumber, 4)
        expectEqual(MouseButton.dpi.cgButtonNumber, nil)
        expectEqual(MouseButton.from(cgButtonNumber: 3), .back)
        expectEqual(MouseButton.from(cgButtonNumber: 0), nil)
        expectEqual(MouseButton.from(cgButtonNumber: 1), nil)
    }
    test("spyMask") {
        expectEqual(MouseButton.pressedInSpyMask(0x0020), [.dpi])
        expectEqual(MouseButton.pressedInSpyMask(0x0001), [])
        expectEqual(MouseButton.pressedInSpyMask(0x0021), [.dpi])
    }
    test("missingActionIsDefault") {
        expectEqual(ButtonMap().action(for: .back), .default)
    }
    test("needsHostModeOnlyForDPI") {
        var m = ButtonMap()
        m.actions[.back] = .doubleClick
        expect(!m.needsHostMode)
        m.actions[.dpi] = .playPause
        expect(m.needsHostMode)
        m.actions[.dpi] = .default
        expect(!m.needsHostMode)
    }
    test("buttonMapJSONRoundTrip") {
        var m = ButtonMap()
        m.actions[.forward] = .back
        m.actions[.dpi] = .playPause
        let back = try JSONDecoder().decode(ButtonMap.self, from: JSONEncoder().encode(m))
        expectEqual(back, m)
    }
    test("storePersistsButtonMap") {
        let d = freshDefaults()
        let s = PresetStore(defaults: d)
        s.buttonMap.actions[.back] = .doubleClick
        expectEqual(PresetStore(defaults: d).buttonMap.action(for: .back), .doubleClick)
    }
    test("presetSavesAndRestoresButtons") {
        let s = PresetStore(defaults: freshDefaults())
        s.buttonMap.actions[.dpi] = .mute
        let p = s.save(name: "B")
        s.buttonMap = ButtonMap()
        s.apply(p.id)
        expectEqual(s.buttonMap.action(for: .dpi), .mute)
    }
    test("oldPresetWithoutButtonsDecodesAndKeepsCurrentMap") {
        let s = PresetStore(defaults: freshDefaults())
        let json = #"[{"id":"\#(UUID().uuidString)","name":"Old","state":{"mode":"solid","zoneColors":[{"r":1,"g":2,"b":3}],"linkZones":true,"speed":0.5,"brightness":1}}]"#
        let presets = try JSONDecoder().decode([Preset].self, from: Data(json.utf8))
        expectEqual(presets[0].buttons, nil)
        s.buttonMap.actions[.back] = .forward
        let p = s.save(name: "x")
        _ = p
        expectEqual(s.buttonMap.action(for: .back), .forward)
    }
    test("actionTitles") {
        expectEqual(ButtonAction.playPause.title, "Play / Pause")
        expect(ButtonAction.allCases.allSatisfy { !$0.title.isEmpty })
    }
}
