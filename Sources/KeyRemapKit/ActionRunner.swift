import AppKit

/// Decodes the `data1` of an NX_SYSDEFINED (subtype 8) event: media/Eject key code, down/up, repeat.
public func decodeSystemDefinedKey(data1: Int) -> (keyCode: Int, isDown: Bool, isRepeat: Bool) {
    ((data1 & 0xFFFF0000) >> 16, ((data1 & 0xFF00) >> 8) == 0xA, (data1 & 0x1) == 1)
}

public enum ActionRunner {
    /// Carries out an event-tap action. `.key`, `.media` and `.disabled` are no-ops here.
    public static func perform(_ action: KeyAction) {
        switch action {
        case .lockScreen: lockScreen()
        case .missionControl: openApp(["/System/Applications/Mission Control.app"])
        case .launchpad: openApp(["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"])
        case .combo(let keyCode, let modifiers):
            postCombo(CGKeyCode(keyCode), CGEventFlags(rawValue: modifiers.rawValue))
        case .key, .media, .disabled: break
        }
    }

    private static func postCombo(_ key: CGKeyCode, _ flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { continue }
            e.flags = flags
            e.post(tap: .cghidEventTap)
        }
    }

    private static func openApp(_ paths: [String]) {
        for path in paths where FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                               configuration: NSWorkspace.OpenConfiguration())
            return
        }
    }

    private static func lockScreen() {
        typealias LockFn = @convention(c) () -> Void
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            unsafeBitCast(sym, to: LockFn.self)()
            return
        }
        postCombo(0x0C, [.maskCommand, .maskControl]) // Ctrl+Cmd+Q
    }
}
