import AppKit
import SwiftUI

/// Creates the settings window on demand and frees it when closed, so nothing is kept while it's hidden.
@MainActor
final class WindowController: NSObject, NSWindowDelegate {
    static let shared = WindowController()
    private var window: NSWindow?
    /// The selected page; kept between openings of the window.
    private let nav = Local<Page?>(.keyboard)

    func show(page: Page) {
        nav.value = page
        show()
    }

    /// "Show in Dock": while the window is open (default) or always.
    static var alwaysInDock: Bool {
        get { UserDefaults.standard.bool(forKey: "dock.always") }
        set {
            UserDefaults.standard.set(newValue, forKey: "dock.always")
            shared.updateDock()
        }
    }

    /// In the Dock (and ⌘-Tab) while the window is open, or always; menu bar only otherwise.
    func updateDock() {
        let visible = Self.alwaysInDock || window?.isVisible == true
        let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "Elements"
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: MainWindow(nav: nav))
            w.setFrameAutosaveName("ElementsMainWindow")
            if !w.setFrameUsingName("ElementsMainWindow") { w.center() }
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        updateDock()
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        KeyEngine.shared.resumeAfterCapture() // a capture in progress must never outlive the window
        DispatchQueue.main.async {
            self.window = nil
            self.updateDock()
        }
    }
}
