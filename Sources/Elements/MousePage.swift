import G102Kit
import SwiftUI

struct MousePage: View {
    @ObservedObject private var c = LightingController.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 6) {
                    Circle().fill(c.connected ? .green : .secondary).frame(width: 8, height: 8)
                    Text(c.connected ? "G102 / G203 connected" : "Mouse not connected").foregroundStyle(.secondary)
                }
            }
            Section("Buttons") {
                if c.accessibilityNeeded {
                    HStack {
                        Text("Button remaps need Accessibility permission so Elements can send clicks and media keys.")
                            .font(.caption)
                        Spacer()
                        Button("Open Settings") { c.openAccessibilitySettings() }
                    }
                }
                ForEach(MouseButton.allCases, id: \.self) { button in
                    Picker(button.title, selection: Binding(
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
