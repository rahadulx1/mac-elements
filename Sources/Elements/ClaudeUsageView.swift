import SwiftUI
import SystemStatsKit

/// Panel section: the 5-hour and weekly Claude limits, when they reset, and a refresh button.
struct ClaudeUsageSection: View {
    @ObservedObject private var claude = ClaudeUsageController.shared

    var body: some View {
        // Keeps the ages and countdowns current; exists only while the panel is open.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = max(context.date, claude.usage?.checkedAt ?? .distantPast)
            VStack(alignment: .leading, spacing: 6) {
                header(now)
                if let u = claude.usage {
                    row("5-hour", u.session, now)
                    row("Weekly", u.week, now)
                }
                if let message { Text(message).font(.caption2).foregroundStyle(Color(nsColor: .systemOrange)) }
            }
        }
        .onAppear { claude.panelOpened() }
    }

    private func header(_ now: Date) -> some View {
        HStack(spacing: 6) {
            Toggle("Claude usage", isOn: Binding(get: { claude.showInMenuBar }, set: { claude.setShowInMenuBar($0) }))
                .toggleStyle(.checkbox).font(.body).foregroundStyle(.primary)
                .help("Show the percentages in the menu bar")
            Spacer()
            Text(status(now)).monospacedDigit()
            Button { claude.refresh() } label: {
                // Same frame for both, so the row doesn't move while checking.
                ZStack {
                    Image(systemName: "arrow.clockwise").opacity(claude.checking ? 0 : 1)
                    if claude.checking { ProgressView().controlSize(.mini) }
                }
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(claude.checking)
            .help("Check now")
            .accessibilityLabel("Check Claude usage now")
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func status(_ now: Date) -> String {
        if claude.checking { return "Checking…" }
        guard let at = claude.usage?.checkedAt else { return "" }
        let minutes = Int(now.timeIntervalSince(at) / 60)
        if minutes < 1 { return "Checked just now" }
        if minutes < 60 { return "Checked \(minutes) min ago" }
        return minutes < 1440 ? "Checked \(minutes / 60) h ago" : "Checked \(minutes / 1440) d ago"
    }

    private var message: String? {
        switch claude.failure {
        case nil: return nil
        case .notInstalled?: return "Claude Code isn't installed on this Mac."
        case .notSignedIn?: return "Sign in to Claude Code with your Claude plan to see limits."
        case .unreadable?: return "Couldn't read the limits from Claude Code. It will try again."
        }
    }

    private func row(_ title: String, _ window: ClaudeUsage.Window?, _ now: Date) -> some View {
        let percent = window?.currentPercent(at: now)
        return HStack(spacing: 8) {
            Text(title).frame(width: 46, alignment: .leading)
            UsageBar(percent: percent ?? 0)
            Text(percent.map { "\($0)%" } ?? "–").monospacedDigit().frame(width: 36, alignment: .trailing)
            Text(reset(window, now)).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).frame(width: 108, alignment: .trailing)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private func reset(_ window: ClaudeUsage.Window?, _ now: Date) -> String {
        guard let date = window?.resetsAt else { return "" }
        if date <= now { return "has reset" }
        if date.timeIntervalSince(now) < 86_400 { return "resets in " + ClaudeUsage.countdown(from: now, to: date) }
        return "resets " + Self.dayAndTime.string(from: date)
    }

    private static let dayAndTime: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEjmm")
        return f
    }()
}

private struct UsageBar: View {
    let percent: Int

    var body: some View {
        GeometryReader { g in
            Capsule().fill(Color.primary.opacity(0.1))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: g.size.width * CGFloat(min(percent, 100)) / 100)
                }
        }
        .frame(height: 6)
    }

    /// NSColor on purpose: Liquid Glass turns SwiftUI's own .orange and .red white.
    private var color: Color {
        percent >= 95 ? Color(nsColor: .systemRed) : percent >= 80 ? Color(nsColor: .systemOrange) : PanelSettings.shared.accent.color ?? .accentColor
    }
}
