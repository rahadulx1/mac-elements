import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        KeyEngine.shared.start()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count {
            _ = LightingController.shared
            ScreenshotExporter.run(into: args[i + 1])
            return
        }
        _ = LightingController.shared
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

@main
struct ElementsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuPanel()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }
}
