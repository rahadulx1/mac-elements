public extension G102Session {
    static let rgbEffectsFeature: UInt16 = 0x8071
    static let perKeyFeature: UInt16 = 0x8081

    /// Number of independently colorable LEDs (3 when per-LED lighting is available, else 1).
    func zoneCount() throws -> Int {
        try featureIndex(for: Self.perKeyFeature) == nil ? 1 : EffectEncoder.ledCount
    }

    /// Shows `state` on the mouse. Built-in effects are stored on the mouse; per-zone colors use
    /// per-LED software control, which the app re-applies on reconnect.
    func apply(_ state: LightingState) throws {
        guard let fx = try featureIndex(for: Self.rgbEffectsFeature) else { throw G102Error.unsupported }
        if EffectEncoder.needsPerLED(state), let pk = try featureIndex(for: Self.perKeyFeature) {
            try request(featureIndex: fx, function: 5, params: [0x01, 0x03, 0x07]) // take software control
            try request(featureIndex: pk, function: 1, params: EffectEncoder.perLEDParams(for: state))
            try request(featureIndex: pk, function: 7)                             // apply frame
        } else {
            try request(featureIndex: fx, function: 1, params: EffectEncoder.clusterParams(for: state))
        }
    }
}
