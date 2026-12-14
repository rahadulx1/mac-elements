import KeyRemapKit
import SwiftUI

struct RuleRow: View {
    @Binding var rule: Rule
    @ObservedObject var capture: KeyCapture
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            sourceView.frame(width: 130, alignment: .leading)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            actionMenu.frame(minWidth: 160, alignment: .leading)
            Spacer(minLength: 0)
            if rule.source != .eject {
                Picker("Keyboards", selection: $rule.scope) {
                    Text("PC").tag(DeviceScope.nonApple)
                    Text("Apple").tag(DeviceScope.apple)
                    Text("Both").tag(DeviceScope.all)
                }
                .labelsHidden().pickerStyle(.menu).frame(width: 80)
                .help("Which keyboards this rule applies to")
            }
            Button(action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Delete rule")
        }
    }

    @ViewBuilder private var sourceView: some View {
        switch rule.source {
        case .eject:
            Text("Eject (Apple)")
        case .key(let usage):
            Button(KeyCatalog.name(for: usage)) {
                capture.begin(.key) { result in
                    if case .key(let k) = result { rule.source = .key(k.usage) }
                }
            }
            .help("Click, then press the key to change it")
        }
    }

    private var actionMenu: some View {
        Menu {
            ForEach(KeyAction.choices, id: \.self) { a in
                Button(a.title) { rule.action = a }
            }
            Divider()
            Menu("Another key") {
                ForEach(KeyCatalog.keys, id: \.usage) { k in
                    Button(k.name) { rule.action = .key(k.usage) }
                }
            }
            Button("Shortcut…") {
                capture.begin(.shortcut) { result in
                    if case .shortcut(let code, let mods) = result {
                        rule.action = .combo(keyCode: code, modifiers: mods)
                    }
                }
            }
        } label: {
            Text(rule.action.title)
        }
        .menuStyle(.borderlessButton)
    }
}
