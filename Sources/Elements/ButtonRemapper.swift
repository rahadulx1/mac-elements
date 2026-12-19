import AppKit
import ApplicationServices
import G102Kit

/// Intercepts Middle/Back/Forward via a CGEventTap and performs mapped actions; DPI presses are fed in via `dpi(pressed:)`.
@MainActor
final class ButtonRemapper {
    /// Tag on events we synthesize so our own tap passes them through ("G102").
    static let marker: Int64 = 0x4731_3032

    var map = ButtonMap()
    /// Back/forward work in every app: apps that understand mouse buttons 4/5 get them, all others get ⌘[ / ⌘].
    var universalBackForward = true

    /// Apps that handle the back/forward mouse buttons themselves (and where ⌘[ means something else, such
    /// as outdent in code editors).
    private static let nativeBackForward: [String] = [
        "com.google.Chrome", "org.mozilla.firefox", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "org.chromium.Chromium", "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "com.jetbrains.", "com.google.android.studio",
        "dev.zed.Zed", "com.sublimetext.",
    ]
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var dpiDown = false

    var isTrusted: Bool { AXIsProcessTrusted() }
    var isRunning: Bool { tap != nil }

    /// Asks macOS to show the Accessibility prompt (once per app identity).
    func promptForTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Installs the event tap. Returns false if Accessibility isn't granted yet.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.otherMouseUp.rawValue)
            | (1 << CGEventType.otherMouseDragged.rawValue)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, ctx in
                let me = Unmanaged<ButtonRemapper>.fromOpaque(ctx!).takeUnretainedValue()
                return MainActor.assumeIsolated { me.handle(type, event) }
            },
            userInfo: ctx)
        else { return false }
        tap = port
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.marker { return Unmanaged.passUnretained(event) }
        let number = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        guard let button = MouseButton.from(cgButtonNumber: number) else { return Unmanaged.passUnretained(event) }
        var action = map.action(for: button)
        if action == .default && universalBackForward {
            if button == .back { action = .back } else if button == .forward { action = .forward }
        }
        guard action != .default else { return Unmanaged.passUnretained(event) }
        if universalBackForward, action == .back || action == .forward, Self.frontAppHandlesButtons() {
            // The app understands the buttons itself: pass the real button (remapped if it was another one).
            if button == (action == .back ? .back : .forward) { return Unmanaged.passUnretained(event) }
        }
        switch type {
        case .otherMouseDown: perform(action, pressed: true)
        case .otherMouseUp: perform(action, pressed: false)
        default: break // swallow drags of a remapped button
        }
        return nil
    }

    /// DPI arrives from HID++ Button Spy; called with the current pressed state.
    func dpi(pressed: Bool) {
        guard pressed != dpiDown else { return }
        dpiDown = pressed
        let action = map.action(for: .dpi)
        if action != .default { perform(action, pressed: pressed) }
    }

    func perform(_ action: ButtonAction, pressed: Bool) {
        switch action {
        case .default, .disabled: break
        case .leftClick: mouse(.left, number: 0, down: pressed)
        case .rightClick: mouse(.right, number: 1, down: pressed)
        case .middleClick: mouse(.center, number: 2, down: pressed)
        case .back, .forward:
            let isBack = action == .back
            if !universalBackForward || Self.frontAppHandlesButtons() {
                mouse(.center, number: isBack ? 3 : 4, down: pressed)
            } else if pressed {
                shortcut(keyCode: isBack ? 0x21 : 0x1E) // ⌘[ / ⌘]
            }
        case .doubleClick:
            guard pressed else { return }
            for n in 1...2 {
                mouse(.left, number: 0, down: true, clickState: n)
                mouse(.left, number: 0, down: false, clickState: n)
            }
        case .playPause: media(16, down: pressed)
        case .nextTrack: media(17, down: pressed)
        case .previousTrack: media(18, down: pressed)
        case .volumeUp: media(0, down: pressed)
        case .volumeDown: media(1, down: pressed)
        case .mute: media(7, down: pressed)
        }
    }

    private func mouse(_ button: CGMouseButton, number: Int, down: Bool, clickState: Int = 1) {
        let location = CGEvent(source: nil)?.location ?? .zero
        let type: CGEventType
        switch button {
        case .left: type = down ? .leftMouseDown : .leftMouseUp
        case .right: type = down ? .rightMouseDown : .rightMouseUp
        default: type = down ? .otherMouseDown : .otherMouseUp
        }
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: button)
        else { return }
        e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(number))
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
        e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        e.post(tap: .cgSessionEventTap)
    }

    private static func frontAppHandlesButtons() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return nativeBackForward.contains { $0.hasSuffix(".") ? id.hasPrefix($0) : id == $0 }
    }

    /// ⌘ + the key, to the frontmost app.
    private func shortcut(keyCode: CGKeyCode) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: down) else { continue }
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            e.post(tap: .cgSessionEventTap)
        }
    }

    /// Media keys are NX system-defined events (subtype 8, NX_KEYTYPE_* codes).
    private func media(_ key: Int, down: Bool) {
        let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
        guard let e = NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
            context: nil, subtype: 8, data1: (key << 16) | ((down ? 0xA : 0xB) << 8), data2: -1)?.cgEvent
        else { return }
        e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        e.post(tap: .cghidEventTap)
    }
}
