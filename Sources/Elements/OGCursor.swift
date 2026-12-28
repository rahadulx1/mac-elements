import AppKit
import CursorKit

/// OG Cursor: the macOS Sequoia pointers on macOS 26 and later. macOS forgets replaced pointers at logout and
/// sometimes on wake or display changes, so while on they are put back on those events, with a slow check behind them.
/// Off: no timer, no observers, nothing in memory.
@MainActor
final class OGCursor: ObservableObject {
    static let shared = OGCursor()

    /// Earlier versions of macOS already have these pointers.
    nonisolated static var isUseful: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    enum Note { case customColor, logOut, failed }

    @Published private(set) var isOn = false
    @Published private(set) var note: Note?

    private static let key = "cursor.og"
    private var switcher: CursorSwitcher?
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private init() {}

    /// Turns it back on if it was on when Elements last ran.
    func start() {
        if Self.isUseful, UserDefaults.standard.bool(forKey: Self.key) { setOn(true) }
    }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        if on {
            guard let s = Self.makeSwitcher(), s.apply() else {
                _ = Self.makeSwitcher()?.restore()
                note = .failed // the saved choice stays, so it is tried again at the next start
                return
            }
            switcher = s
            isOn = true
            watch()
            refreshNote()
        } else {
            unwatch()
            let restored = switcher?.restore() ?? true
            switcher = nil
            isOn = false
            note = restored ? nil : .logOut
        }
        UserDefaults.standard.set(on, forKey: Self.key)
    }

    /// With a custom pointer colour macOS draws its own arrow and ignores replaced ones.
    func refreshNote() {
        guard isOn else { return }
        let custom = UserDefaults(suiteName: "com.apple.universalaccess")?.bool(forKey: "cursorIsCustomized") ?? false
        let new: Note? = custom ? .customColor : nil
        if new != note { note = new }
    }

    func openPointerSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Seeing_Display") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func makeSwitcher() -> CursorSwitcher? {
        guard let system = WindowServerCursors(),
              let url = Bundle.main.url(forResource: "SequoiaCursors", withExtension: "plist"),
              let data = try? Data(contentsOf: url), let set = CursorSet(data: data) else { return nil }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return CursorSwitcher(system: system, set: set,
                              backup: support.appendingPathComponent("Elements/original-cursors.plist"))
    }

    private func watch() {
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.didWakeNotification), (workspace, NSWorkspace.screensDidWakeNotification),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification),
            (.default, NSApplication.didChangeScreenParametersNotification),
        ]
        observers = events.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { _ = OGCursor.shared.switcher?.apply() }
            })
        }
        let t = Timer(timeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let s = OGCursor.shared.switcher, !s.isApplied else { return }
                _ = s.apply()
            }
        }
        t.tolerance = 15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func unwatch() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        timer?.invalidate()
        timer = nil
    }
}
