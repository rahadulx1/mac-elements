import AppKit
import ApplicationServices
import IOKit
import KeyRemapKit

/// Owns hidutil work on a private serial queue (never touched from the main actor).
final class HIDMapper: @unchecked Sendable {
    private let queue = DispatchQueue(label: "elements.hid")
    private var mapped: [Keyboard] = []

    func apply(_ rules: CompiledRules, done: @escaping @Sendable ([Keyboard]) -> Void) {
        queue.async {
            let keyboards = HIDUtil.externalKeyboards()
            for k in keyboards { HIDUtil.apply(k.isApple ? rules.apple : rules.nonApple, to: k) }
            // Keyboards that were mapped before but are gone now need nothing; reconnecting re-applies.
            self.mapped = keyboards
            done(keyboards)
        }
    }

    func clear(done: @escaping @Sendable () -> Void) {
        queue.async { self.clearAll(); done() }
    }

    /// Used on quit so the mappings are gone before the process exits.
    func clearSync() { queue.sync { clearAll() } }

    private func clearAll() {
        for k in Set(mapped + HIDUtil.externalKeyboards()) { HIDUtil.clear(k) }
        mapped = []
    }
}

private let tapCallback: CGEventTapCallBack = { _, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let engine = Unmanaged<KeyEngine>.fromOpaque(refcon).takeUnretainedValue()
    return MainActor.assumeIsolated { engine.handleTap(type, event) }
}

@MainActor
final class KeyEngine: ObservableObject {
    static let shared = KeyEngine()

    private let store = RuleStore(url: RuleStore.standardURL)
    private let mapper = HIDMapper()
    private var compiled = CompiledRules()
    private var tap: CFMachPort?
    private var trustTimer: Timer?
    private var notifyPort: IONotificationPortRef?
    private var addedIter: io_iterator_t = 0
    private var reapplyWork: DispatchWorkItem?
    private var suspended = false
    private var started = false
    private let nxSysDefined: UInt32 = 14
    private let nxKeyTypeEject = 14

    @Published var rules: RuleSet {
        didSet {
            guard rules != oldValue else { return }
            recompile()
            if ruleError == nil { try? store.save(rules) } // never persist a set that can't compile
        }
    }
    @Published private(set) var enabled: Bool
    @Published private(set) var mappedKeyboards: [Keyboard] = []
    @Published private(set) var needsAccessibility = false
    @Published private(set) var ruleError: String?

    private init() {
        rules = store.load()
        enabled = UserDefaults.standard.object(forKey: "keyboardEnabled") as? Bool ?? true
        do { compiled = try compile(rules.rules) } catch { ruleError = Self.describe(error) }
    }

    // MARK: Public API

    func start() {
        guard !started else { return }
        started = true
        if enabled && wantsTap {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
        watchDevices()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.scheduleReapply() } }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.mapper.clearSync() } }
        applyState()
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: "keyboardEnabled")
        applyState()
    }

    /// Pause all remapping while the editor records a key, so the key reads as physically pressed.
    func suspendForCapture() { suspended = true; applyState() }
    func resumeAfterCapture() { guard suspended else { return }; suspended = false; applyState() }

    func resetToDefaults() { rules = .defaults }

    func refreshAccessibility() {
        needsAccessibility = enabled && wantsTap && !AXIsProcessTrusted()
        if !needsAccessibility && active && wantsTap { startTap() }
    }

    // MARK: State

    private var active: Bool { enabled && !suspended }
    private var wantsTap: Bool { !compiled.triggers.isEmpty || compiled.eject != nil }

    private func recompile() {
        do {
            compiled = try compile(rules.rules)
            ruleError = nil
        } catch {
            ruleError = Self.describe(error) // keep the last valid mapping active
            return
        }
        if started { applyState() }
    }

    private func applyState() {
        if active {
            if wantsTap { startTap() } else if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
            mapper.apply(compiled) { [weak self] keyboards in
                Task { @MainActor in self?.mappedKeyboards = keyboards }
            }
        } else {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
            mapper.clear { [weak self] in
                Task { @MainActor in self?.mappedKeyboards = [] }
            }
        }
        refreshAccessibility()
    }

    private func scheduleReapply() {
        reapplyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.active else { return }
                self.applyState()
            }
        }
        reapplyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// Re-apply mappings whenever a HID device appears (keyboard plugged in / reconnected).
    private func watchDevices() {
        notifyPort = IONotificationPortCreate(kIOMainPortDefault)
        guard let port = notifyPort else { return }
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let cb: IOServiceMatchingCallback = { refcon, iter in
            while case let s = IOIteratorNext(iter), s != 0 { IOObjectRelease(s) }
            guard let refcon else { return }
            let engine = Unmanaged<KeyEngine>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { engine.scheduleReapply() }
        }
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification,
                                         IOServiceMatching("IOHIDEventService"), cb, ctx, &addedIter)
        while case let s = IOIteratorNext(addedIter), s != 0 { IOObjectRelease(s) } // arm
    }

    // MARK: Event tap

    private func startTap() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: true); return }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << nxSysDefined)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                                           callback: tapCallback, userInfo: ctx) else {
            // No Accessibility permission yet: retry until granted, then stop the timer.
            if trustTimer == nil {
                trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, AXIsProcessTrusted() else { return }
                        self.trustTimer?.invalidate(); self.trustTimer = nil
                        if self.active && self.wantsTap { self.startTap() }
                        self.refreshAccessibility()
                    }
                }
            }
            return
        }
        tap = port
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    fileprivate func handleTap(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap, active { CGEvent.tapEnable(tap: t, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if type.rawValue == nxSysDefined { // Eject arrives as NX_SYSDEFINED (subtype 8)
            guard let eject = compiled.eject, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
                return Unmanaged.passUnretained(event)
            }
            let key = decodeSystemDefinedKey(data1: ns.data1)
            guard key.keyCode == nxKeyTypeEject else { return Unmanaged.passUnretained(event) }
            if key.isDown && !key.isRepeat { DispatchQueue.main.async { ActionRunner.perform(eject) } }
            return nil
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        guard let action = compiled.triggers[code] else { return Unmanaged.passUnretained(event) }
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            DispatchQueue.main.async { ActionRunner.perform(action) }
        }
        return nil // swallow the trigger key
    }

    private static func describe(_ error: Error) -> String {
        guard let e = error as? CompileError else { return "\(error)" }
        switch e {
        case .duplicateSource(.key(let u)): return "Two rules use the same key (\(KeyCatalog.name(for: u))) for the same keyboards."
        case .duplicateSource(.eject): return "Two rules use the Eject key."
        case .tooManyTriggeredActions(let max): return "At most \(max) different shortcuts or system actions can be used at once."
        case .invalidEjectAction: return "Eject can only lock the screen, open Mission Control or Launchpad, send a shortcut, or do nothing."
        case .duplicateEject: return "Only one rule can use the Eject key."
        case .reservedTriggerKey: return "F13-F20 are reserved for Elements' own shortcuts and can't be used as a target."
        }
    }
}
