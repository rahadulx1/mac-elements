import KeyRemapKit
import SwiftUI

struct KeyboardPage: View {
    @ObservedObject private var engine = KeyEngine.shared
    @StateObject private var capture = KeyCapture()
    @StateObject private var confirmReset = Local(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if engine.needsAccessibility && !ScreenshotExporter.isRunning { accessibilityBox }
            if let e = engine.ruleError {
                Label(e, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
            }
            if let hint = capture.hint {
                Text(hint).font(.callout).padding(8).frame(maxWidth: .infinity)
                    .background(.blue.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
            }
            List {
                ForEach($engine.rules.rules) { $rule in
                    RuleRow(rule: $rule, capture: capture) {
                        capture.end()
                        engine.rules.rules.removeAll { $0.id == rule.id }
                    }
                }
            }
            .frame(minHeight: 200)
            HStack {
                Button("Add rule") {
                    capture.begin(.key) { result in
                        if case .key(let k) = result {
                            engine.rules.rules.append(Rule(source: .key(k.usage),
                                                           action: .media(HID.consumer(0xCD)), scope: .nonApple))
                        }
                    }
                }
                Spacer()
                Button("Reset to defaults…") { confirmReset.value = true }
            }
        }
        .padding()
        .navigationTitle("Keyboard")
        .onDisappear { capture.end() }
        .confirmationDialog("Reset all keyboard rules to the Make Magic defaults?",
                            isPresented: $confirmReset.value) {
            Button("Reset", role: .destructive) { capture.end(); engine.resetToDefaults() }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Key remapping").font(.headline)
                if !engine.enabled {
                    Text("Off").font(.caption).foregroundStyle(.secondary)
                } else if engine.mappedKeyboards.isEmpty {
                    Text("No external keyboard detected").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(engine.mappedKeyboards.map { $0.name + ($0.isApple ? " (Apple)" : "") }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("Enabled", isOn: Binding(get: { engine.enabled }, set: { engine.setEnabled($0) }))
                .toggleStyle(.switch).labelsHidden()
        }
    }

    private var accessibilityBox: some View {
        HStack {
            Text("Accessibility permission is needed for shortcuts, Eject and screen lock.").font(.caption)
            Spacer()
            Button("Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
        .padding(8)
        .background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }
}
