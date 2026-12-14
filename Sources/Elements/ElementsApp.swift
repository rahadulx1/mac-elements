import SwiftUI

@main
struct ElementsApp: App {
    var body: some Scene {
        MenuBarExtra("Elements", systemImage: "keyboard") {
            Button("Quit") { NSApp.terminate(nil) }
        }
    }
}
