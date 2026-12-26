import SwiftUI
import SystemStatsKit

/// Main window: what the menu bar item shows, how often it updates, and the panel's sections and look.
struct MenuBarPage: View {
    @ObservedObject private var stats = StatsController.shared
    @ObservedObject private var layout = PanelSettings.shared
    @ObservedObject private var claude = ClaudeUsageController.shared

    var body: some View {
        Form {
            Section {
                ForEach(Array(stats.order.enumerated()), id: \.element) { i, m in
                    HStack(spacing: 10) {
                        Image(systemName: m.symbolName).frame(width: 22).foregroundStyle(.secondary)
                        Text(m.title).foregroundStyle(stats.isSelected(m) ? .primary : .secondary)
                        Spacer()
                        Button { stats.move(m, by: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless).disabled(i == 0).help("Move left in the menu bar")
                        Button { stats.move(m, by: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless).disabled(i == stats.order.count - 1).help("Move right in the menu bar")
                        Toggle("Show", isOn: Binding(get: { stats.isSelected(m) }, set: { stats.setSelected(m, $0) }))
                            .toggleStyle(.switch).labelsHidden().help("Show in the menu bar")
                    }
                }
                HStack(spacing: 10) {
                    Image(systemName: "asterisk").frame(width: 22).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claude usage").foregroundStyle(claude.showInMenuBar ? .primary : .secondary)
                        Text("5-hour and weekly limits, checked every 10 minutes through Claude Code.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Show", isOn: Binding(get: { claude.showInMenuBar }, set: { claude.setShowInMenuBar($0) }))
                        .toggleStyle(.switch).labelsHidden().help("Show in the menu bar")
                }
                Picker("Update stats every", selection: Binding(get: { stats.interval }, set: { stats.setInterval($0) })) {
                    ForEach(StatsController.intervals, id: \.self) { s in
                        Text(s == 1 ? "1 second" : "\(Int(s)) seconds").tag(s)
                    }
                }
            } header: {
                Text("Menu bar")
            } footer: {
                Text("Top to bottom here is left to right in the menu bar. Slower updates use less energy. With nothing on, the menu bar shows just the Elements icon.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ForEach(Array(layout.order.enumerated()), id: \.element) { i, s in
                    HStack(spacing: 10) {
                        Image(systemName: s.symbol).frame(width: 22).foregroundStyle(.secondary)
                        Text(s.title).foregroundStyle(layout.isShown(s) ? .primary : .secondary)
                        Spacer()
                        if s.collapsible {
                            Toggle("Expanded", isOn: Binding(get: { layout.isExpanded(s) }, set: { layout.setExpanded(s, $0) }))
                                .toggleStyle(.checkbox)
                                .disabled(!layout.isShown(s))
                                .help("Unchecked: the section starts folded, showing only its header")
                        }
                        Button { layout.move(s, by: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless).disabled(i == 0).help("Move up")
                        Button { layout.move(s, by: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless).disabled(i == layout.order.count - 1).help("Move down")
                        Toggle("Show", isOn: Binding(get: { layout.isShown(s) }, set: { layout.setShown(s, $0) }))
                            .toggleStyle(.switch).labelsHidden().help("Show in the panel")
                    }
                    let parts = PanelPart.parts(of: s)
                    if !parts.isEmpty && layout.isShown(s) {
                        HStack(spacing: 14) {
                            ForEach(parts) { p in
                                Toggle(p.title, isOn: Binding(get: { layout.isShown(p) }, set: { layout.setShown(p, $0) }))
                                    .toggleStyle(.checkbox)
                            }
                        }
                        .font(.caption)
                        .padding(.leading, 32)
                    }
                }
            } header: {
                Text("Panel sections")
            } footer: {
                Text("Switch sections, and the parts inside them, on or off, and put them in your order. A part that is off does no work at all: no readings, no timers. Open and Quit are always at the bottom.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Panel look") {
                Picker("Background", selection: $layout.glass) {
                    ForEach(PanelGlass.allCases) { Text($0.title).tag($0) }
                }
                if #unavailable(macOS 26.0) {
                    Text("Liquid Glass needs macOS 26; this Mac uses the frosted style.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Accent colour") {
                    HStack(spacing: 6) {
                        ForEach(PanelAccent.allCases) { a in
                            Button { layout.accent = a } label: {
                                Circle().fill(a.swatch).frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(layout.accent == a ? 0.9 : 0), lineWidth: 2)
                                        .padding(-3))
                                    .overlay(a == .system ? Image(systemName: "gearshape.fill").font(.system(size: 9))
                                        .foregroundStyle(.white) : nil)
                            }
                            .buttonStyle(.plain)
                            .help(a == .system ? "System accent colour" : a.title)
                        }
                    }
                    .padding(.vertical, 3)
                }
                Picker("Spacing", selection: $layout.density) {
                    ForEach(PanelDensity.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Spacer()
                    Button("Reset panel to default") { layout.resetLayout() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Menu Bar")
    }
}
