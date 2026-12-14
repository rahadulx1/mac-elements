public struct RGB: Codable, Equatable, Hashable, Sendable {
    public var r: UInt8, g: UInt8, b: UInt8
    public init(r: UInt8, g: UInt8, b: UInt8) { self.r = r; self.g = g; self.b = b }

    /// From 0...1 components (e.g. NSColor); out-of-range values such as wide-gamut colors are clamped.
    public init(unitRed: Double, green: Double, blue: Double) {
        func byte(_ v: Double) -> UInt8 { UInt8((min(max(v.isFinite ? v : 0, 0), 1) * 255).rounded()) }
        self.init(r: byte(unitRed), g: byte(green), b: byte(blue))
    }
}

public enum Mode: String, Codable, CaseIterable, Sendable {
    case solid, breathing, cycle, wave, custom, off
}

public struct LightingState: Codable, Equatable, Sendable {
    public var mode: Mode
    public var zoneColors: [RGB]
    public var linkZones: Bool
    /// 0 (slowest) ... 1 (fastest)
    public var speed: Double
    /// 0 ... 1
    public var brightness: Double

    public init(mode: Mode, zoneColors: [RGB], linkZones: Bool, speed: Double, brightness: Double) {
        self.mode = mode
        self.zoneColors = zoneColors
        self.linkZones = linkZones
        self.speed = speed
        self.brightness = brightness
    }

    public static let `default` = LightingState(
        mode: .solid,
        zoneColors: Array(repeating: RGB(r: 0x00, g: 0xA0, b: 0xFF), count: 3),
        linkZones: true, speed: 0.5, brightness: 1.0)

    /// The color a given zone shows, honoring link and custom-mode rules.
    public func color(forZone zone: Int) -> RGB {
        let fallback = zoneColors.first ?? RGB(r: 255, g: 255, b: 255)
        let perZone = mode == .custom && !linkZones
        guard perZone, zoneColors.indices.contains(zone) else { return fallback }
        return zoneColors[zone]
    }
}
