import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        KeyEngine.shared.start()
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
    @StateObject private var keys = KeyEngine.shared
    @StateObject private var login = LaunchAtLogin.shared
    @StateObject private var lights = LightingController.shared

    var body: some Scene {
        MenuBarExtra {
            Toggle("Keyboard remap", isOn: Binding(get: { keys.enabled }, set: { keys.setEnabled($0) }))
            Toggle("Mouse lights", isOn: Binding(get: { !lights.isOff }, set: { lights.setOff(!$0) }))
            Divider()
            Button("Open Elements…") { WindowController.shared.show() }
                .keyboardShortcut(",")
            Toggle("Launch at Login", isOn: $login.isEnabled)
            Divider()
            Button("Quit Elements") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: keys.enabled ? "keyboard.fill" : "keyboard")
        }
    }
}
