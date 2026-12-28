import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(WindowController.alwaysInDock ? .regular : .accessory)
        KeyEngine.shared.start()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count {
            _ = LightingController.shared
            ScreenshotExporter.run(into: args[i + 1])
            return
        }
        _ = LightingController.shared
        StatusItemController.shared.install()
        Notifier.shared.start()
        LowBatteryAlerts.shared.start()
        BluetoothController.shared.start()
        StatsController.shared.alertsChanged() // alerts can read stats now that notifications are set up
        HotKeys.shared.start()
        Caffeine.shared.start()
        OGCursor.shared.start()
        UpdateChecker.shared.start()
        ClaudeUsageController.shared.start()
        if (UserDefaults.standard.string(forKey: "cleaner.schedule") ?? "off") != "off" { CleanerController.shared.startSchedule() }
        _ = ClipboardHistory.shared
        if !UserDefaults.standard.bool(forKey: "didShowWindow") {
            UserDefaults.standard.set(true, forKey: "didShowWindow")
            WindowController.shared.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowController.shared.show()
        return true
    }
}

/// Plain AppKit entry point: the menu bar item, panel and settings window are all AppKit-hosted, and a
/// SwiftUI `App` would open a scene window at launch.
@main
enum ElementsMain {
    @MainActor private static let delegate = AppDelegate()

    @MainActor static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.mainMenu = mainMenu()
        app.run()
    }

    /// Never shown (the app has no Dock icon), but it gives the settings window the standard shortcuts:
    /// copy/paste/undo in text fields, ⌘W and ⌘Q.
    @MainActor private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: String, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: Selector(action), keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        submenu("Elements", [item("Quit Elements", "terminate:", "q")])
        submenu("File", [item("Close Window", "performClose:", "w")])
        submenu("Edit", [
            item("Undo", "undo:", "z"), item("Redo", "redo:", "z", [.command, .shift]), .separator(),
            item("Cut", "cut:", "x"), item("Copy", "copy:", "c"), item("Paste", "paste:", "v"),
            item("Select All", "selectAll:", "a"),
        ])
        return main
    }
}
