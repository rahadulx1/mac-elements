/// Buttons the app can remap. Left/right are deliberately excluded so the user can't lock themselves out.
public enum MouseButton: String, Codable, CaseIterable, Sendable, CodingKeyRepresentable {
    case middle, back, forward, dpi

    /// CGEvent mouseEventButtonNumber, or nil for DPI (seen only via HID++ Button Spy).
    public var cgButtonNumber: Int? {
        switch self {
        case .middle: return 2
        case .back: return 3
        case .forward: return 4
        case .dpi: return nil
        }
    }

    public static func from(cgButtonNumber n: Int) -> MouseButton? {
        allCases.first { $0.cgButtonNumber == n }
    }

    /// Bit in the 0x8110 Button Spy notification mask (verified on hardware: DPI = 0x0020).
    static let dpiSpyBit: UInt16 = 0x0020

    public static func pressedInSpyMask(_ mask: UInt16) -> Set<MouseButton> {
        mask & dpiSpyBit != 0 ? [.dpi] : []
    }

    public var title: String {
        switch self {
        case .middle: return "Middle"
        case .back: return "Back"
        case .forward: return "Forward"
        case .dpi: return "DPI"
        }
    }
}

public enum ButtonAction: String, Codable, CaseIterable, Sendable {
    case `default`, leftClick, rightClick, middleClick, back, forward, doubleClick
    case playPause, nextTrack, previousTrack, volumeUp, volumeDown, mute, disabled

    public var title: String {
        switch self {
        case .default: return "Default"
        case .leftClick: return "Left click"
        case .rightClick: return "Right click"
        case .middleClick: return "Middle click"
        case .back: return "Back"
        case .forward: return "Forward"
        case .doubleClick: return "Double click"
        case .playPause: return "Play / Pause"
        case .nextTrack: return "Next track"
        case .previousTrack: return "Previous track"
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .mute: return "Mute"
        case .disabled: return "Disabled"
        }
    }
}

public struct ButtonMap: Codable, Equatable, Sendable {
    public var actions: [MouseButton: ButtonAction]

    public init(actions: [MouseButton: ButtonAction] = [:]) { self.actions = actions }

    public func action(for button: MouseButton) -> ButtonAction { actions[button] ?? .default }

    /// DPI can only be intercepted with the mouse in host mode.
    public var needsHostMode: Bool { action(for: .dpi) != .default }
}
