import AppKit
import KeyRemapKit

enum CaptureResult {
    case key(CatalogKey)
    case shortcut(keyCode: UInt16, modifiers: Modifiers)
}

/// Records one physical key (or a shortcut). Remapping is suspended while recording so a Win key
/// reads as "Left Win" and not as the Option key it is normally remapped to.
@MainActor
final class KeyCapture: ObservableObject {
    enum Mode { case key, shortcut }

    @Published private(set) var capturing = false
    @Published private(set) var hint: String?
    private var monitor: Any?
    private var mode = Mode.key
    private var completion: ((CaptureResult) -> Void)?

    func begin(_ mode: Mode, completion: @escaping (CaptureResult) -> Void) {
        end()
        self.mode = mode
        self.completion = completion
        hint = mode == .key ? "Press the key… (Esc to cancel)" : "Press the shortcut… (Esc to cancel)"
        capturing = true
        KeyEngine.shared.suspendForCapture()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) ?? event }
        }
    }

    func end() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        completion = nil
        hint = nil
        if capturing {
            capturing = false
            KeyEngine.shared.resumeAfterCapture()
        }
    }

    private static let modifierFlag: [UInt16: NSEvent.ModifierFlags] = [
        54: .command, 55: .command, 56: .shift, 60: .shift, 57: .capsLock,
        58: .option, 61: .option, 59: .control, 62: .control,
    ]

    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.type == .keyDown && event.keyCode == 53 { end(); return nil } // Esc cancels
        var result: CaptureResult?
        switch (mode, event.type) {
        case (.key, .flagsChanged):
            if let flag = Self.modifierFlag[event.keyCode], event.modifierFlags.contains(flag),
               let key = KeyCatalog.key(forMacKeyCode: event.keyCode) {
                result = .key(key)
            }
        case (.key, .keyDown):
            if let key = KeyCatalog.key(forMacKeyCode: event.keyCode) { result = .key(key) }
            else { hint = "That key isn't supported. Try another (Esc to cancel)" }
        case (.shortcut, .keyDown):
            var mods: Modifiers = []
            if event.modifierFlags.contains(.command) { mods.insert(.command) }
            if event.modifierFlags.contains(.shift) { mods.insert(.shift) }
            if event.modifierFlags.contains(.option) { mods.insert(.option) }
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            result = .shortcut(keyCode: event.keyCode, modifiers: mods)
        default: break
        }
        if let result {
            let done = completion
            end()
            done?(result)
        }
        return nil
    }
}
