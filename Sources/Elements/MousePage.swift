import G102Kit
import SwiftUI

struct MousePage: View {
    @ObservedObject private var c = LightingController.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 6) {
                    Circle().fill(c.connected ? .green : .secondary).frame(width: 8, height: 8)
                    Text(c.connected ? "G102 / G203 connected (lighting and DPI button)" : "No G102 / G203 connected (lighting and DPI button)").foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Back and forward work in every app", isOn: $c.universalBackForward)
            } footer: {
                Text("The side buttons go back and forward in Finder, Safari, Music, Xcode and every other app. Browsers and code editors get the buttons themselves; other apps get ⌘[ and ⌘]. Needs Accessibility permission.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Buttons") {
                Text("Middle, back and forward remaps work with any non-Apple mouse. The DPI button works only with a G102 / G203.")
                    .font(.caption).foregroundStyle(.secondary)
                if c.accessibilityNeeded {
                    HStack {
                        Text("Button remaps need Accessibility permission so Elements can send clicks and media keys.")
                            .font(.caption)
                        Spacer()
                        Button("Open Settings") { c.openAccessibilitySettings() }
                    }
                }
                ForEach(MouseButton.allCases, id: \.self) { button in
                    Picker(button == .dpi ? "DPI (G102 / G203 only)" : button.title, selection: Binding(
                        get: { c.buttonMap.action(for: button) },
                        set: { c.setAction($0, for: button) })) {
                        ForEach(ButtonAction.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Mouse")
    }
}
