import SwiftUI
import SystemStatsKit

/// The menu bar panel: the sections chosen on the Menu Bar page, in their order, then Open/Quit.
/// Each section observes only its own controller, so a change re-renders just that part.
struct MenuPanel: View {
    @ObservedObject private var layout = PanelSettings.shared

    var body: some View {
        let sections = layout.visibleSections
        VStack(alignment: .leading, spacing: layout.density.spacing) {
            UpdateBanner()
            ForEach(Array(sections.enumerated()), id: \.element) { i, s in
                if i > 0 { Divider() }
                view(for: s)
            }
            if !sections.isEmpty { Divider() }
            HStack {
                Button("Open Elements…") {
                    StatusItemController.shared.closePanel()
                    WindowController.shared.show()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(layout.density.padding)
        .frame(width: 310)
        .tint(layout.accent.color)
        .panelGlass(layout.glass, tint: layout.accent.color)
    }

    @ViewBuilder private func view(for s: PanelSection) -> some View {
        switch s {
        case .caffeine: CaffeineSection()
        case .cursor: OGCursorSection()
        case .claude: ClaudeUsageSection()
        case .controls: ControlsSection()
        case .system: SystemSection()
        case .cleaner: QuickCleanRow(c: CleanerController.shared)
        case .bluetooth: BluetoothPanelSection(bt: BluetoothController.shared)
        case .utilities: UtilitiesSection()
        case .startup: StartupSection()
        }
    }
}

/// A section with a clickable header (chevron, title, summary) that folds its content away.
struct CollapsibleSection<Content: View>: View {
    let section: PanelSection
    let title: String
    let summary: String
    @ViewBuilder let content: () -> Content
    @ObservedObject private var layout = PanelSettings.shared

    var body: some View {
        let expanded = layout.isExpanded(section)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                layout.setExpanded(section, !expanded)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(summary).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded { content() }
        }
    }
}

private struct ControlsSection: View {
    @ObservedObject private var keys = KeyEngine.shared
    @ObservedObject private var lights = LightingController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Keyboard remap", isOn: Binding(get: { keys.enabled }, set: { keys.setEnabled($0) }))
                .toggleStyle(.switch)
            Toggle("Mouse lights", isOn: Binding(get: { !lights.isOff }, set: { lights.setOff(!$0) }))
                .toggleStyle(.switch)
        }
    }
}

private struct SystemSection: View {
    @ObservedObject private var stats = StatsController.shared
    @ObservedObject private var layout = PanelSettings.shared

    var body: some View {
        CollapsibleSection(section: .system, title: "System", summary: summary) {
            VStack(alignment: .leading, spacing: 6) {
                if layout.isShown(.statList) {
                    ForEach(stats.order, id: \.self) { m in
                        HStack {
                            Toggle(m.title, isOn: Binding(get: { stats.isSelected(m) }, set: { stats.setSelected(m, $0) }))
                                .toggleStyle(.checkbox)
                            Spacer()
                            Text(stats.panelValues[m] ?? "–").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    Text("Checked items show in the menu bar with their icon.").font(.caption2).foregroundStyle(.secondary)
                }
                if layout.isShown(.statList) && (layout.isShown(.graphs) || layout.isShown(.macBattery) || layout.isShown(.topApps)) {
                    Divider()
                }
                SystemExtras(stats: stats)
            }
        }
        .onAppear { stats.setPanelVisible(true) }
        .onDisappear { stats.setPanelVisible(false) }
        // Folding or hiding parts changes what needs reading.
        .onReceive(layout.objectWillChange) { _ in DispatchQueue.main.async { stats.panelLayoutChanged() } }
    }

    /// Shown while folded: CPU and memory at a glance.
    private var summary: String {
        guard !PanelSettings.shared.isExpanded(.system) else { return "" }
        return ["CPU " + (stats.panelValues[.cpu] ?? "–"), stats.panelValues[.memory].map { "Mem " + $0 }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

private struct StartupSection: View {
    @ObservedObject private var login = LaunchAtLogin.shared

    var body: some View {
        Toggle("Launch at login", isOn: $login.isEnabled)
    }
}

/// Menu bar quick clean: one click scans every category and cleans the default selection, with progress.
private struct QuickCleanRow: View {
    @ObservedObject var c: CleanerController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                status.font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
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
        } else if c.quickPending {
            ProgressView().controlSize(.small)
            Button("Cancel") { c.cancelQuickClean() }
        } else {
            Button("Clean") { c.quickClean() }
                .disabled(c.isScanning)
                .help("Find junk and delete it in one go (the Cleaner page's default selection)")
        }
    }

    @ViewBuilder private var status: some View {
        if c.isCleaning, let p = c.progress {
            Text("Cleaning \(min(p.done + 1, p.total)) of \(p.total) · Freed \(CleanerPage.format(p.freedBytes))")
        } else if c.quickPending {
            Text("Finding junk…")
        } else if c.quickFoundNothing {
            Text("No junk found")
        } else if let r = c.lastReport, !c.lastRunWasPreview {
            Text("Freed \(CleanerPage.format(r.freedBytes))"
                 + (c.waiting.isEmpty ? "" : " · waiting for \(c.waitingGroups.map(\.name).joined(separator: ", "))"))
        } else if c.isScanning {
            Text("Scanning for junk…")
        } else {
            Text("Junk cleaner")
        }
    }
}
