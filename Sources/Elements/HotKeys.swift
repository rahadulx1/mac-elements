import AppKit
import Carbon.HIToolbox
import KeyRemapKit

/// System-wide shortcuts through the Carbon hot-key API: no permission needed and no cost until pressed.
@MainActor
final class HotKeys: ObservableObject {
    static let shared = HotKeys()

    enum Action: String, CaseIterable, Identifiable {
        case openPanel, toggleRemap, pasteHistory
        var id: String { rawValue }
        var title: String {
            switch self {
            case .openPanel: return "Open the menu bar panel"
            case .toggleRemap: return "Turn keyboard remapping on or off"
            case .pasteHistory: return "Paste from clipboard history"
            }
        }
        var defaultShortcut: Shortcut {
            switch self {
            case .openPanel: return Shortcut(keyCode: UInt16(kVK_ANSI_E), modifiers: [.control, .option, .command])
            case .toggleRemap: return Shortcut(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option, .command])
            case .pasteHistory: return Shortcut(keyCode: UInt16(kVK_ANSI_V), modifiers: [.option])
            }
        }
    }

    struct Shortcut: Codable, Equatable {
        var keyCode: UInt16
        var modifiers: Modifiers
        var title: String { KeyAction.combo(keyCode: keyCode, modifiers: modifiers).title }
        var carbonModifiers: UInt32 {
            var m: UInt32 = 0
            if modifiers.contains(.command) { m |= UInt32(cmdKey) }
            if modifiers.contains(.shift) { m |= UInt32(shiftKey) }
            if modifiers.contains(.option) { m |= UInt32(optionKey) }
            if modifiers.contains(.control) { m |= UInt32(controlKey) }
            return m
        }
    }

    /// A missing entry = the action has no shortcut.
    @Published private(set) var shortcuts: [Action: Shortcut] = [:]
    /// A shortcut macOS refused (already taken by another app).
    @Published private(set) var failed: Set<Action> = []
    private var refs: [Action: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    private init() {
        for a in Action.allCases {
            if let data = UserDefaults.standard.data(forKey: "hotkey." + a.rawValue) {
                // Saved "none" decodes to nil and leaves the action without a shortcut.
                if let s = try? JSONDecoder().decode(Shortcut.self, from: data) { shortcuts[a] = s }
            } else {
                shortcuts[a] = a.defaultShortcut
            }
        }
    }

    func start() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let raw = Int(id.id)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if raw < Action.allCases.count { HotKeys.shared.perform(Action.allCases[raw]) }
                    else { HotKeys.shared.temporaryHandlers[raw]?() }
                }
            }
            return noErr
        }, 1, &spec, nil, &handler)
        Action.allCases.forEach(register)
    }

    func set(_ a: Action, _ s: Shortcut?) {
        shortcuts[a] = s
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: "hotkey." + a.rawValue)
        register(a)
    }

    /// Re-registers an action after something it depends on changed (clipboard history on/off).
    func refresh(_ a: Action) { register(a) }

    // MARK: - Temporary keys (only while the clipboard picker is open)

    private var temporaryRefs: [Int: EventHotKeyRef] = [:]
    fileprivate var temporaryHandlers: [Int: () -> Void] = [:]

    /// Registers `keyCode`+`modifiers` until `removeTemporary()`; ids start at 100.
    func addTemporary(_ id: Int, keyCode: Int, modifiers: Modifiers, _ action: @escaping () -> Void) {
        var ref: EventHotKeyRef?
        let s = Shortcut(keyCode: UInt16(keyCode), modifiers: modifiers)
        guard handler != nil, RegisterEventHotKey(UInt32(keyCode), s.carbonModifiers, EventHotKeyID(signature: OSType(0x454C_4D54), id: UInt32(id)),
                                                  GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return }
        temporaryRefs[id] = ref
        temporaryHandlers[id] = action
    }

    func removeTemporary() {
        temporaryRefs.values.forEach { UnregisterEventHotKey($0) }
        temporaryRefs = [:]
        temporaryHandlers = [:]
    }

    private func register(_ a: Action) {
        if let ref = refs.removeValue(forKey: a) { UnregisterEventHotKey(ref) }
        failed.remove(a)
        // ⌥V would otherwise stop typing "√" even with the clipboard history off.
        if a == .pasteHistory && !ClipboardHistory.shared.enabled { return }
        guard handler != nil, let s = shortcuts[a] else { return }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x454C_4D54), id: UInt32(Action.allCases.firstIndex(of: a)!)) // "ELMT"
        if RegisterEventHotKey(UInt32(s.keyCode), s.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
            refs[a] = ref
        } else {
            failed.insert(a)
        }
    }

    private func perform(_ a: Action) {
        switch a {
        case .openPanel:
            StatusItemController.shared.togglePanel()
        case .pasteHistory:
            ClipboardPicker.shared.pressed()
        case .toggleRemap:
            let on = !KeyEngine.shared.enabled
            KeyEngine.shared.setEnabled(on)
            Notifier.shared.post(id: "hotkey.remap", title: on ? "Keyboard remapping on" : "Keyboard remapping off",
                                 body: on ? "Your key remaps apply again." : "Keys work as printed until you turn it back on.")
        }
    }
}
