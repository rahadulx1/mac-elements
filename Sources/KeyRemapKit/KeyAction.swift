/// Modifier flags; raw values equal `CGEventFlags` so they can be posted directly.
public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public static let shift = Modifiers(rawValue: 1 << 17)
    public static let control = Modifiers(rawValue: 1 << 18)
    public static let option = Modifiers(rawValue: 1 << 19)
    public static let command = Modifiers(rawValue: 1 << 20)
}

public enum KeyAction: Codable, Hashable, Sendable {
    /// Direct remap to another keyboard-page key (done by hidutil).
    case key(HIDUsage)
    /// Direct remap to a consumer-page key such as play/pause (done by hidutil).
    case media(HIDUsage)
    case lockScreen
    case missionControl
    case launchpad
    case combo(keyCode: UInt16, modifiers: Modifiers)
    /// The key does nothing.
    case disabled

    /// True when the action is carried out by the event tap via a hidden trigger key.
    public var needsTrigger: Bool {
        switch self {
        case .key, .media: return false
        case .lockScreen, .missionControl, .launchpad, .combo, .disabled: return true
        }
    }

    public var title: String {
        switch self {
        case .key(let u): return KeyCatalog.name(for: u)
        case .media(let u): return KeyCatalog.name(for: u)
        case .lockScreen: return "Lock screen"
        case .missionControl: return "Mission Control"
        case .launchpad: return "Launchpad"
        case .disabled: return "Do nothing"
        case .combo(let keyCode, let mods):
            var s = ""
            if mods.contains(.control) { s += "⌃" }
            if mods.contains(.option) { s += "⌥" }
            if mods.contains(.shift) { s += "⇧" }
            if mods.contains(.command) { s += "⌘" }
            return s + (KeyCatalog.key(forMacKeyCode: keyCode)?.name ?? "Key \(keyCode)")
        }
    }

    /// Actions offered in the UI picker.
    public static let choices: [KeyAction] = [
        .lockScreen, .missionControl, .launchpad,
        .media(HID.consumer(0xB6)), .media(HID.consumer(0xCD)), .media(HID.consumer(0xB5)),
        .media(HID.consumer(0xE2)), .media(HID.consumer(0xEA)), .media(HID.consumer(0xE9)),
        .combo(keyCode: 0x15, modifiers: [.command, .shift]),
        .combo(keyCode: 0x0F, modifiers: [.command]),
        .disabled,
    ]
}
