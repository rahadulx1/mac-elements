public extension G102Session {
    static let onboardProfilesFeature: UInt16 = 0x8100
    static let buttonSpyFeature: UInt16 = 0x8110

    /// On: switch to host mode and start Button Spy so the DPI button is reported via `onSpyMask`
    /// instead of changing DPI. Off: stop spying and return to onboard mode. Mode is volatile (replug resets it).
    func setButtonSpy(_ on: Bool) throws {
        guard let onboard = try featureIndex(for: Self.onboardProfilesFeature),
              let spy = try featureIndex(for: Self.buttonSpyFeature) else { throw G102Error.unsupported }
        spyFeatureIndex = spy
        if on {
            try request(featureIndex: onboard, function: 1, params: [0x02])
            try request(featureIndex: spy, function: 1)
        } else {
            try request(featureIndex: spy, function: 2)
            try request(featureIndex: onboard, function: 1, params: [0x01])
        }
    }
}
