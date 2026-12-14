/// Encodes lighting for the G102/G203 LIGHTSYNC, matching the layout OpenRGB uses for this mouse.
/// - Built-in effects: RGB Effects (0x8071) fn 1 setRgbClusterEffect.
/// - Per-LED colors:   Per-Key Lighting (0x8081) fn 1, then fn 7 to apply.
public enum EffectEncoder {
    /// Effect *indices* in the mouse's cluster-0 effect list (not effect IDs).
    public enum Effect: UInt8 { case off = 0x00, fixed = 0x01, cycle = 0x02, wave = 0x03, breathing = 0x04 }

    public static let ledCount = 3

    /// Period in ms: speed 0 → 20000, speed 1 → 1000.
    static func periodMs(_ speed: Double) -> UInt16 {
        UInt16((20000 - min(max(speed, 0), 1) * 19000).rounded())
    }

    static func percent(_ v: Double) -> UInt8 { max(1, UInt8((min(max(v, 0), 1) * 100).rounded())) }
    static func scale(_ c: UInt8, _ b: Double) -> UInt8 { UInt8((Double(c) * min(max(b, 0), 1)).rounded()) }

    static func effect(for state: LightingState) -> Effect {
        guard state.brightness > 0 else { return .off }
        switch state.mode {
        case .off: return .off
        case .solid, .custom: return .fixed
        case .breathing: return .breathing
        case .cycle: return .cycle
        case .wave: return .wave
        }
    }

    /// True when the state can only be shown with per-LED colors (different colors per zone).
    public static func needsPerLED(_ state: LightingState) -> Bool {
        guard effect(for: state) == .fixed else { return false }
        return state.mode == .custom && !state.linkZones
    }

    public static func clusterParams(for state: LightingState) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 13)
        let e = effect(for: state)
        p[1] = e.rawValue
        p[12] = 0x01
        let c = state.color(forZone: 0)
        let period = periodMs(state.speed)
        let hi = UInt8(period >> 8), lo = UInt8(period & 0xFF)
        switch e {
        case .off:
            break
        case .fixed:
            p[2] = scale(c.r, state.brightness); p[3] = scale(c.g, state.brightness); p[4] = scale(c.b, state.brightness)
            p[5] = 0x02
        case .breathing:
            p[2] = c.r; p[3] = c.g; p[4] = c.b
            p[5] = hi; p[6] = lo
            p[8] = percent(state.brightness)
        case .cycle:
            p[7] = hi; p[8] = lo
            p[9] = percent(state.brightness)
        case .wave:
            p[8] = lo; p[9] = 0x01; p[10] = percent(state.brightness); p[11] = hi
        }
        return p
    }

    public static func perLEDParams(for state: LightingState) -> [UInt8] {
        var p: [UInt8] = []
        for led in 0..<ledCount {
            let c = state.color(forZone: led)
            p += [UInt8(led + 1), scale(c.r, state.brightness), scale(c.g, state.brightness), scale(c.b, state.brightness)]
        }
        return p + [0xFF]
    }
}
