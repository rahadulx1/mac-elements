import Foundation
@testable import G102Kit

func effectEncoderTests() {
    let red = RGB(r: 255, g: 0, b: 0)
    func state(_ mode: Mode, colors: [RGB] = [RGB(r: 255, g: 0, b: 0)], linked: Bool = true,
               speed: Double = 0.5, brightness: Double = 1) -> LightingState {
        LightingState(mode: mode, zoneColors: colors, linkZones: linked, speed: speed, brightness: brightness)
    }

    // Cluster effects (feature 0x8071 fn 1): [cluster, effectIndex, ...mode data..., byte 12 = 0x01]
    test("solidFullBrightness") {
        let p = EffectEncoder.clusterParams(for: state(.solid))
        expectEqual(Array(p.prefix(6)), [0, 0x01, 255, 0, 0, 0x02])
        expectEqual(p[12], 0x01)
    }
    test("solidHalfBrightnessScalesColor") {
        let p = EffectEncoder.clusterParams(for: state(.solid, brightness: 0.5))
        expectEqual(Array(p.prefix(5)), [0, 0x01, 128, 0, 0])
    }
    test("breathingLayout") {
        let p = EffectEncoder.clusterParams(for: state(.breathing, speed: 1))
        expectEqual(p[1], 0x04)
        expectEqual(Array(p[2...4]), [255, 0, 0])
        expectEqual(Array(p[5...6]), [0x03, 0xE8])
        expectEqual(p[8], 100)
    }
    test("breathingSpeedZeroIsTwentySeconds") {
        let p = EffectEncoder.clusterParams(for: state(.breathing, speed: 0))
        expectEqual(Array(p[5...6]), [0x4E, 0x20])
    }
    test("cycleLayout") {
        let p = EffectEncoder.clusterParams(for: state(.cycle, speed: 1, brightness: 0.5))
        expectEqual(Array(p.prefix(2)), [0, 0x02])
        expectEqual(Array(p[7...8]), [0x03, 0xE8])
        expectEqual(p[9], 50)
    }
    test("waveLayout") {
        let p = EffectEncoder.clusterParams(for: state(.wave, speed: 0, brightness: 1))
        expectEqual(p[1], 0x03)
        expectEqual(p[8], 0x20)   // period low
        expectEqual(p[9], 0x01)   // left → right
        expectEqual(p[10], 100)
        expectEqual(p[11], 0x4E)  // period high
    }
    test("zeroBrightnessIsOff") {
        expectEqual(EffectEncoder.clusterParams(for: state(.breathing, brightness: 0))[1], 0x00)
    }
    test("offMode") {
        expectEqual(Array(EffectEncoder.clusterParams(for: state(.off)).prefix(2)), [0, 0x00])
    }

    // Per-LED colors (feature 0x8081 fn 1): [1,r,g,b, 2,r,g,b, 3,r,g,b, 0xFF]
    test("perLEDUsesZoneColors") {
        let colors = [red, RGB(r: 0, g: 255, b: 0), RGB(r: 0, g: 0, b: 255)]
        let p = EffectEncoder.perLEDParams(for: state(.custom, colors: colors, linked: false))
        expectEqual(p, [1, 255, 0, 0, 2, 0, 255, 0, 3, 0, 0, 255, 0xFF])
    }
    test("perLEDScalesBrightness") {
        let p = EffectEncoder.perLEDParams(for: state(.custom, colors: [red, red, red], linked: false, brightness: 0.5))
        expectEqual(p[1], 128)
    }
    test("perLEDMissingZoneFallsBackToFirst") {
        let p = EffectEncoder.perLEDParams(for: state(.custom, colors: [red], linked: false))
        expectEqual(Array(p[9...11]), [255, 0, 0])
    }
    test("perLEDLinkedSolidUsesFirstColor") {
        let colors = [red, RGB(r: 0, g: 255, b: 0), RGB(r: 0, g: 0, b: 255)]
        let p = EffectEncoder.perLEDParams(for: state(.solid, colors: colors, linked: true))
        expectEqual(Array(p[5...7]), [255, 0, 0])
    }
    test("needsPerLED") {
        expect(EffectEncoder.needsPerLED(state(.custom, linked: false)))
        expect(!EffectEncoder.needsPerLED(state(.solid, linked: false)))
        expect(!EffectEncoder.needsPerLED(state(.custom, linked: true)))
        expect(!EffectEncoder.needsPerLED(state(.solid, linked: true)))
        expect(!EffectEncoder.needsPerLED(state(.breathing, linked: false)))
        expect(!EffectEncoder.needsPerLED(state(.custom, linked: false, brightness: 0)))
    }

    test("linkedCustomShowsOneColor") {
        let colors = [red, RGB(r: 0, g: 255, b: 0), RGB(r: 0, g: 0, b: 255)]
        let s = state(.custom, colors: colors, linked: true)
        expectEqual(s.color(forZone: 2), red)
    }
    test("unlinkedSolidShowsOneColor") {
        let colors = [red, RGB(r: 0, g: 255, b: 0), RGB(r: 0, g: 0, b: 255)]
        expectEqual(state(.solid, colors: colors, linked: false).color(forZone: 1), red)
    }
    test("rgbFromUnitClamps") {
        expectEqual(RGB(unitRed: 1.2, green: -0.1, blue: 0.5), RGB(r: 255, g: 0, b: 128))
    }
    test("stateJSONRoundTrip") {
        let s = state(.custom, colors: [red, RGB(r: 1, g: 2, b: 3)], linked: false, speed: 0.3, brightness: 0.7)
        let back = try JSONDecoder().decode(LightingState.self, from: JSONEncoder().encode(s))
        expectEqual(back, s)
    }
    test("defaultState") {
        let d = LightingState.default
        expectEqual(d.mode, .solid)
        expectEqual(d.zoneColors, Array(repeating: RGB(r: 0x00, g: 0xA0, b: 0xFF), count: 3))
        expectEqual(d.linkZones, true)
    }
}
