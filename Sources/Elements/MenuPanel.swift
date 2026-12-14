import SwiftUI
import SystemStatsKit

struct MenuPanel: View {
    @ObservedObject private var keys = KeyEngine.shared
    @ObservedObject private var lights = LightingController.shared
    @ObservedObject private var login = LaunchAtLogin.shared
    @ObservedObject private var stats = StatsController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Keyboard remap", isOn: Binding(get: { keys.enabled }, set: { keys.setEnabled($0) }))
                .toggleStyle(.switch)
            Toggle("Mouse lights", isOn: Binding(get: { !lights.isOff }, set: { lights.setOff(!$0) }))
                .toggleStyle(.switch)
            Divider()
            Text("System").font(.caption).foregroundStyle(.secondary)
            ForEach(Metric.allCases, id: \.self) { m in
                HStack {
                    Toggle(m.title, isOn: Binding(get: { stats.isSelected(m) }, set: { stats.setSelected(m, $0) }))
                        .toggleStyle(.checkbox)
                    Spacer()
                    Text(StatsFormat.value(m, stats.snapshot)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Text("Checked items show in the menu bar with their icon.").font(.caption2).foregroundStyle(.secondary)
            Divider()
            Toggle("Launch at login", isOn: $login.isEnabled)
            HStack {
                Button("Open Elements…") { WindowController.shared.show() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 290)
        .onAppear { stats.setPanelVisible(true) }
        .onDisappear { stats.setPanelVisible(false) }
    }
}

/// MenuBarExtra draws only one icon and one text from a multi-view label, so with stats selected the whole
/// label is rendered into a single template image (macOS tints it for light/dark menu bars).
struct MenuBarLabel: View {
    @ObservedObject private var keys = KeyEngine.shared
    @ObservedObject private var stats = StatsController.shared

    var body: some View {
        if let image = renderedImage() {
            Image(nsImage: image)
        } else {
            Image(systemName: keys.enabled ? "keyboard.fill" : "keyboard")
        }
    }

    private func renderedImage() -> NSImage? {
        let metrics = Metric.allCases.filter(stats.isSelected)
        guard !metrics.isEmpty else { return nil }
        let content = HStack(spacing: 8) {
            Image(systemName: keys.enabled ? "keyboard.fill" : "keyboard")
            ForEach(metrics, id: \.self) { m in
                HStack(spacing: 2) {
                    Image(systemName: m.symbolName)
                    Text(StatsFormat.menuBarValue(m, stats.snapshot)).monospacedDigit()
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.black)
        .fixedSize()
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let image = renderer.nsImage else { return nil }
        image.isTemplate = true
        return image
    }
}
