import SwiftUI
import SystemStatsKit

/// "Elements x.y is available" at the top of the panel.
struct UpdateBanner: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        if let a = updates.available {
            Button { updates.openDownload() } label: {
                Label("Elements \(a.version) is available. Download…", systemImage: "arrow.down.circle.fill")
                    .font(.caption)
            }
            .buttonStyle(.link)
        }
    }
}

/// A small line graph of the last minute or so of readings, scaled to its own maximum.
struct Sparkline: View {
    let values: [Double]
    var maxValue: Double? = nil
    var color: Color = .accentColor

    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1 else { return }
            let top = max(maxValue ?? (values.max() ?? 1), 1e-9)
            let step = size.width / CGFloat(StatsController.historyLength - 1)
            let x0 = size.width - step * CGFloat(values.count - 1)
            var line = Path()
            for (i, v) in values.enumerated() {
                let p = CGPoint(x: x0 + step * CGFloat(i), y: size.height * (1 - CGFloat(min(v / top, 1))))
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: x0, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .color(color.opacity(0.18)))
            ctx.stroke(line, with: .color(color), lineWidth: 1.2)
        }
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.05)))
    }
}

/// System section extras: graphs, the MacBook battery, and the busiest apps with Quit.
struct SystemExtras: View {
    @ObservedObject var stats: StatsController
    @ObservedObject private var layout = PanelSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if layout.isShown(.graphs) { graphs }
            if layout.isShown(.macBattery), let b = stats.macBattery { battery(b) }
            if layout.isShown(.topApps) { TopAppsList() }
        }
    }

    private var graphs: some View {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("CPU").font(.caption2).foregroundStyle(.secondary)
                    Sparkline(values: stats.cpuHistory, maxValue: 100)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Download").font(.caption2).foregroundStyle(.secondary)
                    Sparkline(values: stats.netHistory.map(\.down), color: .green)
                }
            }
    }

    @ViewBuilder private func battery(_ b: MacBattery) -> some View {
                HStack {
                    Label("Battery", systemImage: b.charging ? "battery.100.bolt" : "battery.75")
                    Spacer()
                    Text(b.summary).monospacedDigit().foregroundStyle(.secondary)
                }
                if b.health != nil || b.cycles != nil {
                    Text([b.health.map { "Health \($0)%" }, b.cycles.map { "\($0) cycles" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary)
                }
    }
}

/// The busiest apps; sampling runs only while this list is on screen.
private struct TopAppsList: View {
    @ObservedObject private var top = TopApps.shared
    @StateObject private var sortByMemory = Local(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Top apps").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $sortByMemory.value) {
                    Text("CPU").tag(false)
                    Text("Memory").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 120).controlSize(.small)
            }
            ForEach(sortByMemory.value ? top.byMemory : top.byCPU) { e in
                AppRow(entry: e, value: sortByMemory.value ? ByteCountFormatter.string(fromByteCount: Int64(e.memory), countStyle: .memory)
                                                         : String(format: "%.0f%%", e.cpu))
            }
        }
        .onAppear { top.watch(true) }
        .onDisappear { top.watch(false) }
    }
}

private struct AppRow: View {
    let entry: TopApps.Entry
    let value: String
    @StateObject private var hover = Local(false)

    var body: some View {
        HStack(spacing: 6) {
            if let url = entry.appURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
            } else {
                Image(systemName: "gearshape").frame(width: 16, height: 16).foregroundStyle(.secondary)
            }
            Text(entry.name).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if hover.value && TopApps.shared.canQuit(entry) {
                Button("Quit") { TopApps.shared.quit(entry) }.controlSize(.small)
            }
            Text(value).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 52, alignment: .trailing)
        }
        .font(.caption)
        .contentShape(Rectangle())
        .onHover { hover.value = $0 }
    }
}

/// Caffeine: one switch, how long, and whether the screen stays on too.
struct CaffeineSection: View {
    @ObservedObject private var caffeine = Caffeine.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Caffeine", systemImage: caffeine.isOn ? "cup.and.saucer.fill" : "cup.and.saucer")
                Spacer()
                Toggle("Caffeine", isOn: Binding(get: { caffeine.isOn },
                                                 set: { $0 ? caffeine.start(minutes: nil) : caffeine.stop() }))
                    .toggleStyle(.switch).labelsHidden()
                    .help("Stops your Mac from going to sleep on its own. Closing the lid still puts it to sleep.")
            }
            HStack {
                Menu(caffeine.label) {
                    ForEach(Caffeine.options, id: \.title) { o in
                        Button(o.title) { caffeine.start(minutes: o.minutes) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Turns Caffeine on for this long")
                Spacer()
                Toggle("Keep screen on", isOn: Binding(get: { caffeine.keepScreenOn }, set: { caffeine.setKeepScreenOn($0) }))
                    .toggleStyle(.checkbox)
            }
            .font(.caption)
        }
    }
}

/// Hide desktop icons, clipboard history.
struct UtilitiesSection: View {
    @ObservedObject private var icons = DesktopIcons.shared
    @ObservedObject private var clip = ClipboardHistory.shared
    @ObservedObject private var layout = PanelSettings.shared

    var body: some View {
        CollapsibleSection(section: .utilities, title: "Utilities", summary: "") {
            VStack(alignment: .leading, spacing: 8) {
                if layout.isShown(.desktopIcons) {
                    Toggle(isOn: Binding(get: { icons.hidden }, set: { icons.setHidden($0) })) {
                        Label("Hide desktop icons", systemImage: "eye.slash")
                    }
                    .toggleStyle(.switch)
                }
                if layout.isShown(.clipboard) { clipboard }
            }
        }
    }

    @ViewBuilder private var clipboard: some View {
                Toggle(isOn: Binding(get: { clip.enabled }, set: { clip.setEnabled($0) })) {
                    Label("Clipboard history", systemImage: "doc.on.clipboard")
                }
                .toggleStyle(.switch)
                if clip.enabled {
                    if clip.items.isEmpty {
                        Text("Copied text appears here (kept in memory only).").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(clip.items.prefix(8).enumerated()), id: \.offset) { _, text in
                                ClipRow(text: text)
                            }
                        }
                        HStack {
                            Button("Clear history") { clip.clear() }.font(.caption).buttonStyle(.link)
                            Spacer()
                            if let s = HotKeys.shared.shortcuts[.pasteHistory] {
                                Text("\(s.title) to paste older items").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
    }
}

private struct ClipRow: View {
    let text: String
    @StateObject private var hover = Local(false)

    var body: some View {
        Button { ClipboardHistory.shared.copy(text) } label: {
            Text(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ⏎ "))
                .lineLimit(1).truncationMode(.tail).font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hover.value ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
        .help("Copy again")
    }
}
