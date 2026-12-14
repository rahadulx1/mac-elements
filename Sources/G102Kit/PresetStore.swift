import Foundation

public struct Preset: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var state: LightingState
    /// nil for presets saved before button remapping existed.
    public var buttons: ButtonMap?
}

/// Current look, the look to restore after "Off", and named presets — persisted on every change.
public final class PresetStore {
    private let defaults: UserDefaults

    public var current: LightingState { didSet { write(current, "current") } }
    public var lastOnState: LightingState? { didSet { write(lastOnState, "lastOnState") } }
    public private(set) var presets: [Preset] { didSet { write(presets, "presets") } }
    public var buttonMap: ButtonMap { didSet { write(buttonMap, "buttonMap") } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        current = Self.read(LightingState.self, "current", defaults) ?? .default
        lastOnState = Self.read(LightingState.self, "lastOnState", defaults)
        presets = Self.read([Preset].self, "presets", defaults) ?? []
        buttonMap = Self.read(ButtonMap.self, "buttonMap", defaults) ?? ButtonMap()
    }

    @discardableResult
    public func save(name: String) -> Preset {
        var trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            var n = presets.count + 1
            while presets.contains(where: { $0.name == "Preset \(n)" }) { n += 1 }
            trimmed = "Preset \(n)"
        }
        if let i = presets.firstIndex(where: { $0.name == trimmed }) {
            presets[i].state = current
            presets[i].buttons = buttonMap
            return presets[i]
        }
        let p = Preset(id: UUID(), name: trimmed, state: current, buttons: buttonMap)
        presets.append(p)
        return p
    }

    public func delete(_ id: UUID) { presets.removeAll { $0.id == id } }

    public func apply(_ id: UUID) {
        guard let p = presets.first(where: { $0.id == id }) else { return }
        current = p.state
        if let b = p.buttons { buttonMap = b }
    }

    private func write<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    private static func read<T: Decodable>(_ type: T.Type, _ key: String, _ d: UserDefaults) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

public extension PresetStore {
    /// Off remembers the current look; on restores it (or the default look).
    func setOff(_ off: Bool) {
        if off {
            if current.mode != .off { lastOnState = current }
            current.mode = .off
        } else if current.mode == .off {
            current = lastOnState ?? .default
            if current.mode == .off { current = .default }
            if current.brightness <= 0 { current.brightness = LightingState.default.brightness }
        }
    }
}
