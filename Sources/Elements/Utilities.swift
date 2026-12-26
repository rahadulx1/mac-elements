import AppKit
import IOKit.pwr_mgt

/// Caffeine: stops the Mac from going to sleep on its own, like `caffeinate`. Costs nothing while on (a power
/// assertion, no polling). Always off after a restart. Closing a MacBook's lid still sleeps it.
@MainActor
final class Caffeine: ObservableObject {
    static let shared = Caffeine()
    /// Durations offered in the panel; nil = until turned off.
    static let options: [(title: String, minutes: Int?)] = [("30 minutes", 30), ("1 hour", 60), ("2 hours", 120),
                                                           ("5 hours", 300), ("Until turned off", nil)]

    @Published private(set) var isOn = false
    @Published private(set) var until: Date?
    /// Off: only the Mac stays awake and the screen may turn off.
    @Published private(set) var keepScreenOn: Bool
    private static let screenKey = "caffeine.keepScreenOn"
    private var assertion: IOPMAssertionID?
    private var timer: Timer?

    private init() {
        keepScreenOn = UserDefaults.standard.bool(forKey: Self.screenKey)
        // Timers stand still while the Mac sleeps (lid closed), so an end time may have passed meanwhile.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleEnd() }
        }
    }

    func start(minutes: Int?) {
        guard hold() else { return }
        until = minutes.map { Date().addingTimeInterval(TimeInterval($0 * 60)) }
        if !isOn { isOn = true }
        scheduleEnd()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let a = assertion { IOPMAssertionRelease(a) }
        assertion = nil
        if isOn { isOn = false }
        if until != nil { until = nil }
    }

    func setKeepScreenOn(_ on: Bool) {
        guard on != keepScreenOn else { return }
        keepScreenOn = on
        UserDefaults.standard.set(on, forKey: Self.screenKey)
        if isOn, !hold() { stop() }
    }

    /// Takes the assertion for the current screen setting, then lets go of the previous one.
    private func hold() -> Bool {
        let type = keepScreenOn ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        var new: IOPMAssertionID = 0
        guard IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Elements: Caffeine" as CFString, &new) == kIOReturnSuccess else { return false }
        if let old = assertion { IOPMAssertionRelease(old) }
        assertion = new
        return true
    }

    private func scheduleEnd() {
        timer?.invalidate()
        timer = nil
        guard isOn, let until else { return }
        let left = until.timeIntervalSinceNow
        guard left > 0 else { return stop() }
        let t = Timer(timeInterval: left, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        t.tolerance = 30
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    var label: String {
        guard let until else { return "Until turned off" }
        let f = DateFormatter()
        f.timeStyle = .short
        return "Until \(f.string(from: until))"
    }
}

/// Hides the icons on the desktop (handy for screen sharing) through Finder's own setting.
@MainActor
final class DesktopIcons: ObservableObject {
    static let shared = DesktopIcons()
    @Published private(set) var hidden: Bool

    private init() {
        hidden = (UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "CreateDesktop") as? Bool) == false
    }

    func setHidden(_ on: Bool) {
        guard on != hidden else { return }
        hidden = on
        DispatchQueue.global(qos: .userInitiated).async {
            Self.run("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", on ? "false" : "true"])
            Self.run("/usr/bin/killall", ["Finder"]) // Finder relaunches itself with the new setting
        }
    }

    nonisolated private static func run(_ tool: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}

/// The last copied texts, in memory only (never written to disk). Off by default; while on it checks the
/// clipboard's change counter once a second. Items that password managers mark as concealed are skipped, and
/// items older than `forgetAfter` are dropped.
@MainActor
final class ClipboardHistory: ObservableObject {
    static let shared = ClipboardHistory()
    static let limit = 20
    /// Choices for forgetting old items, in minutes; nil = keep until Elements quits.
    static let forgetOptions: [(title: String, minutes: Int?)] = [("30 minutes", 30), ("1 hour", 60), ("2 hours", 120),
                                                                 ("6 hours", 360), ("1 day", 1440), ("Never", nil)]

    struct Item: Equatable {
        let text: String
        let copied: Date
    }

    @Published private(set) var enabled: Bool
    @Published private(set) var entries: [Item] = []
    @Published private(set) var forgetAfter: Int?
    var items: [String] { entries.map(\.text) }
    private var timer: Timer?
    private var lastChange = NSPasteboard.general.changeCount
    private static let skippedTypes: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                                    "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: "clipboard.enabled")
        forgetAfter = d.object(forKey: "clipboard.forgetMinutes") == nil ? 120
            : (d.integer(forKey: "clipboard.forgetMinutes") > 0 ? d.integer(forKey: "clipboard.forgetMinutes") : nil)
        apply()
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: "clipboard.enabled")
        if !on { entries = [] }
        apply()
        HotKeys.shared.refresh(.pasteHistory)
    }

    func setForgetAfter(_ minutes: Int?) {
        forgetAfter = minutes
        UserDefaults.standard.set(minutes ?? 0, forKey: "clipboard.forgetMinutes")
        prune()
    }

    private func apply() {
        if enabled, timer == nil {
            lastChange = NSPasteboard.general.changeCount
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !enabled {
            timer?.invalidate()
            timer = nil
        }
    }

    private func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChange else { prune(); return }
        lastChange = pb.changeCount
        let types = Set((pb.types ?? []).map(\.rawValue))
        guard types.isDisjoint(with: Self.skippedTypes), let text = pb.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var list = entries.filter { $0.text != text }
        list.insert(Item(text: text, copied: Date()), at: 0)
        entries = Array(list.prefix(Self.limit))
    }

    /// Drops items copied longer ago than `forgetAfter`.
    private func prune() {
        guard let m = forgetAfter, let oldest = entries.last, Date().timeIntervalSince(oldest.copied) > Double(m * 60) else { return }
        let cutoff = Date().addingTimeInterval(-Double(m * 60))
        entries.removeAll { $0.copied < cutoff }
    }

    /// Puts an earlier item back on the clipboard (it moves to the top).
    func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        poll()
    }

    func clear() { entries = [] }
}
