import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KeyRemapKit
import SwiftUI

/// ⌥V paste picker: the first press shows the clipboard history with the newest item picked; each further
/// press (keep ⌥ held) moves one item older. Releasing ⌥ pastes the picked item into the frontmost app;
/// ⇧ steps back, Esc cancels. The window never takes focus, so the paste lands where you were typing.
@MainActor
final class ClipboardPicker: ObservableObject {
    static let shared = ClipboardPicker()

    @Published private(set) var index = 0
    @Published private(set) var items: [String] = []
    private var window: NSPanel?
    private var releaseTimer: Timer?
    private var modifiers: NSEvent.ModifierFlags = []

    var isOpen: Bool { window != nil }

    /// The paste-history shortcut was pressed.
    func pressed() {
        if isOpen { step(1); return }
        items = ClipboardHistory.shared.items
        guard !items.isEmpty else { NSSound.beep(); return }
        index = 0
        let shortcut = HotKeys.shared.shortcuts[.pasteHistory]
        modifiers = Self.flags(shortcut?.modifiers ?? [.option])
        show()
        // Step back with ⇧ added, cancel with Esc (with or without the shortcut's modifiers held).
        if let s = shortcut {
            HotKeys.shared.addTemporary(100, keyCode: Int(s.keyCode), modifiers: s.modifiers.union(.shift)) { [weak self] in self?.step(-1) }
            HotKeys.shared.addTemporary(101, keyCode: kVK_Escape, modifiers: s.modifiers) { [weak self] in self?.close(paste: false) }
        }
        HotKeys.shared.addTemporary(102, keyCode: kVK_Escape, modifiers: []) { [weak self] in self?.close(paste: false) }
        // Releasing the modifier is the "paste" signal; checking the flags needs no permission and runs only now.
        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).isSuperset(of: self.modifiers) {
                    self.close(paste: true)
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        releaseTimer = t
    }

    private func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        index = (index + delta + items.count) % items.count // wraps: after the oldest comes the newest again
    }

    private func show() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let host = NSHostingView(rootView: PickerView(picker: self))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        // On the screen with the mouse, a third of the way down.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.maxY - f.height / 3 - panel.frame.height / 2))
        }
        panel.orderFrontRegardless()
        window = panel
    }

    private func close(paste: Bool) {
        releaseTimer?.invalidate()
        releaseTimer = nil
        HotKeys.shared.removeTemporary()
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        guard paste, items.indices.contains(index) else { return }
        let text = items[index]
        ClipboardHistory.shared.copy(text)
        guard AXIsProcessTrusted() else {
            Notifier.shared.post(id: "clipboard.paste", title: "Copied, press ⌘V to paste",
                                 body: "Allow Elements under Accessibility to paste automatically.")
            return
        }
        // A moment for the modifier release to reach the frontmost app, then ⌘V.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let src = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = .maskCommand
                e?.post(tap: .cghidEventTap)
            }
        }
    }

    private static func flags(_ m: Modifiers) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m.contains(.command) { f.insert(.command) }
        if m.contains(.option) { f.insert(.option) }
        if m.contains(.control) { f.insert(.control) }
        if m.contains(.shift) { f.insert(.shift) }
        return f
    }
}

private struct PickerView: View {
    @ObservedObject var picker: ClipboardPicker

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Clipboard · release to paste · ⇧ back · esc cancel")
                .font(.caption2).foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach(Array(picker.items.prefix(ClipboardHistory.limit).enumerated()), id: \.offset) { i, text in
                HStack(spacing: 8) {
                    Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                    Text(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ⏎ "))
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .font(.callout)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .foregroundStyle(i == picker.index ? Color.white : Color.primary)
                .background(RoundedRectangle(cornerRadius: 6).fill(i == picker.index ? Color.accentColor : Color.clear))
            }
        }
        .padding(10)
        .frame(width: 420)
        .panelGlass(PanelSettings.shared.glass, tint: PanelSettings.shared.accent.color, cornerRadius: 14)
    }
}
