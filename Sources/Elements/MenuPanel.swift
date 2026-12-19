import SwiftUI
import SystemStatsKit

struct MenuPanel: View {
    @ObservedObject private var keys = KeyEngine.shared
    @ObservedObject private var lights = LightingController.shared
    @ObservedObject private var login = LaunchAtLogin.shared
    @ObservedObject private var stats = StatsController.shared
    @ObservedObject private var cleaner = CleanerController.shared
    @ObservedObject private var bluetooth = BluetoothController.shared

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
                    Text(stats.panelValues[m] ?? "–").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Text("Checked items show in the menu bar with their icon.").font(.caption2).foregroundStyle(.secondary)
            QuickCleanRow(c: cleaner)
            Divider()
            BluetoothPanelSection(bt: bluetooth)
            Divider()
            Toggle("Launch at login", isOn: $login.isEnabled)
            HStack {
                Button("Open Elements…") { WindowController.shared.show() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 310)
        .panelGlass()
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

    /// Fixed width for the stacked speed text: the widest of the possible shapes, measured once so
    /// the bar doesn't jump and nothing is truncated.
    private static let networkTextWidth: CGFloat = {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        let samples = ["↑999B", "↑999K", "↑999M", "↑9.9M", "↑999G"]
        return ceil(samples.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0)
    }()

    /// The last rendered image and the items it shows: SwiftUI re-runs this body for unrelated changes
    /// (the keyboard toggle), and rendering is the expensive part.
    private static var cache: (items: [StatsController.LabelItem], image: NSImage)?

    private func renderedImage() -> NSImage? {
        let items = stats.labelItems
        guard !items.isEmpty else { return nil }
        if let c = Self.cache, c.items == items { return c.image }
        let content = HStack(spacing: 8) {
            ForEach(items, id: \.metric) { item in
                HStack(spacing: 2) {
                    // The ↑/↓ arrows already label the speed, so it gets no icon.
                    if let down = item.text2 {
                        VStack(alignment: .trailing, spacing: -2) {
                            Text(item.text)
                            Text(down)
                        }
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .frame(width: Self.networkTextWidth, alignment: .trailing)
                    } else {
                        Image(systemName: item.metric.symbolName)
                        Text(item.text).monospacedDigit()
                    }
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
        Self.cache = (items, image)
        return image
    }
}

/// Menu bar quick clean: Clean → scan every category (default selection) → "Delete X" → clean, with progress.
private struct QuickCleanRow: View {
    @ObservedObject var c: CleanerController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                status.font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                if c.quickArmed && !c.isCleaning {
                    Button("Cancel") { c.cancelQuickClean() }
                }
                button
            }
            if c.isCleaning, let p = c.progress {
                ProgressView(value: Double(min(p.done, p.total)), total: Double(max(p.total, 1)))
            }
        }
    }

    @ViewBuilder private var button: some View {
        if c.isCleaning {
            ProgressView().controlSize(.small)
        } else if c.quickArmed && !c.isScanning {
            Button("Delete \(CleanerPage.format(c.selectedBytes))") { c.quickClean() }
                .keyboardShortcut(.defaultAction)
                .disabled(c.selectedItems.isEmpty)
        } else {
            Button("Clean") { c.quickClean() }.disabled(c.isScanning)
        }
    }

    @ViewBuilder private var status: some View {
        if c.isScanning {
            Text("Scanning for junk…")
        } else if c.isCleaning, let p = c.progress {
            Text("Cleaning \(min(p.done + 1, p.total)) of \(p.total) · Freed \(CleanerPage.format(p.freedBytes))")
        } else if c.quickArmed {
            Text(c.selectedItems.isEmpty ? "Nothing to clean" : "\(c.selectedItems.count) items found")
        } else if let r = c.lastReport, !c.lastRunWasPreview {
            Text("Freed \(CleanerPage.format(r.freedBytes))"
                 + (c.waiting.isEmpty ? "" : " · waiting for \(c.waitingGroups.map(\.name).joined(separator: ", "))"))
        } else {
            Text("Junk cleaner")
        }
    }
}
