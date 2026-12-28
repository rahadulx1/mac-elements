import SwiftUI

/// A block of the menu bar panel. The panel shows the visible ones in `PanelSettings.order`.
enum PanelSection: String, CaseIterable, Identifiable {
    case caffeine, cursor, claude, controls, system, cleaner, bluetooth, utilities, startup
    var id: String { rawValue }

    var title: String {
        switch self {
        case .caffeine: return "Caffeine (keep the Mac awake)"
        case .cursor: return "OG Cursor (macOS Sequoia pointers)"
        case .claude: return "Claude usage"
        case .controls: return "Keyboard & mouse toggles"
        case .system: return "System stats"
        case .cleaner: return "Junk cleaner"
        case .bluetooth: return "Bluetooth"
        case .utilities: return "Utilities (desktop icons, clipboard)"
        case .startup: return "Launch at login"
        }
    }

    var symbol: String {
        switch self {
        case .caffeine: return "cup.and.saucer"
        case .cursor: return "cursorarrow"
        case .claude: return "asterisk"
        case .controls: return "switch.2"
        case .system: return "gauge.with.dots.needle.33percent"
        case .cleaner: return "sparkles"
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        case .utilities: return "wrench.and.screwdriver"
        case .startup: return "power"
        }
    }

    /// Sections with a header that folds them away.
    var collapsible: Bool { self == .system || self == .bluetooth || self == .utilities }
}

/// A part inside a panel section that can be switched off on its own. Hidden parts do no work at all.
enum PanelPart: String, CaseIterable, Identifiable {
    case statList, graphs, macBattery, topApps, desktopIcons, clipboard
    var id: String { rawValue }
    var section: PanelSection {
        switch self {
        case .statList, .graphs, .macBattery, .topApps: return .system
        case .desktopIcons, .clipboard: return .utilities
        }
    }
    var title: String {
        switch self {
        case .statList: return "Stats list"
        case .graphs: return "Graphs"
        case .macBattery: return "Mac battery"
        case .topApps: return "Top apps"
        case .desktopIcons: return "Hide desktop icons"
        case .clipboard: return "Clipboard history"
        }
    }
    static func parts(of s: PanelSection) -> [PanelPart] { allCases.filter { $0.section == s } }
}

enum PanelGlass: String, CaseIterable, Identifiable {
    case regular, clear, tinted, frosted
    var id: String { rawValue }
    var title: String {
        switch self {
        case .regular: return "Glass"
        case .clear: return "Clear glass"
        case .tinted: return "Tinted glass"
        case .frosted: return "Frosted"
        }
    }
}

enum PanelAccent: String, CaseIterable, Identifiable {
    case system, blue, purple, pink, red, orange, yellow, green, graphite
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// nil = the system accent colour.
    var color: Color? {
        switch self {
        case .system: return nil
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .graphite: return .gray
        }
    }
    var swatch: Color { color ?? .accentColor }
}

enum PanelDensity: String, CaseIterable, Identifiable {
    case compact, standard, roomy
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var spacing: CGFloat { switch self { case .compact: return 6; case .standard: return 10; case .roomy: return 14 } }
    var padding: CGFloat { switch self { case .compact: return 10; case .standard: return 14; case .roomy: return 18 } }
}

/// How the menu bar panel looks and what it shows. Stored in UserDefaults; changes apply to an open panel live.
@MainActor
final class PanelSettings: ObservableObject {
    static let shared = PanelSettings()
    static let defaultOrder: [PanelSection] = {
        let all: [PanelSection] = [.caffeine, .cursor, .claude, .bluetooth, .system, .cleaner, .utilities, .controls, .startup]
        // Before macOS 26 the system's own cursors are the OG ones.
        return all.filter { $0 != .cursor || OGCursor.isUseful }
    }()
    /// Claude usage runs a check every 10 minutes, so it starts switched off.
    private static let defaultHidden: Set<PanelSection> = [.claude]
    /// Bumped when `defaultOrder` changes, so a saved order from before is replaced once.
    private static let orderVersion = 2

    @Published private(set) var order: [PanelSection]
    @Published private(set) var hidden: Set<PanelSection>
    @Published private(set) var collapsed: Set<PanelSection>
    @Published private(set) var hiddenParts: Set<PanelPart>
    @Published var glass: PanelGlass { didSet { defaults.set(glass.rawValue, forKey: Keys.glass) } }
    @Published var accent: PanelAccent { didSet { defaults.set(accent.rawValue, forKey: Keys.accent) } }
    @Published var density: PanelDensity { didSet { defaults.set(density.rawValue, forKey: Keys.density) } }

    private enum Keys {
        static let order = "panel.order", hidden = "panel.hidden", collapsed = "panel.collapsed", hiddenParts = "panel.hiddenParts"
        static let glass = "panel.glass", accent = "panel.accent", density = "panel.density"
        static let legacyBluetoothExpanded = "bluetooth.expanded"
        static let orderVersion = "panel.orderVersion"
        /// Set once the sections added in 1.3 (Caffeine, Claude usage) got their starting state.
        static let added13 = "panel.sectionsAdded13"
    }
    private let defaults = UserDefaults.standard

    private init() {
        if defaults.integer(forKey: Keys.orderVersion) < Self.orderVersion {
            defaults.removeObject(forKey: Keys.order)
            defaults.set(Self.orderVersion, forKey: Keys.orderVersion)
        }
        order = Self.normalized((defaults.stringArray(forKey: Keys.order) ?? []).compactMap(PanelSection.init))
        hidden = Set((defaults.stringArray(forKey: Keys.hidden) ?? []).compactMap(PanelSection.init))
        hiddenParts = Set((defaults.stringArray(forKey: Keys.hiddenParts) ?? []).compactMap(PanelPart.init))
        if let saved = defaults.stringArray(forKey: Keys.collapsed) {
            collapsed = Set(saved.compactMap(PanelSection.init))
        } else {
            // Bluetooth starts collapsed; keep the choice made with the earlier chevron.
            collapsed = defaults.bool(forKey: Keys.legacyBluetoothExpanded) ? [] : [.bluetooth]
        }
        glass = PanelGlass(rawValue: defaults.string(forKey: Keys.glass) ?? "") ?? .regular
        accent = PanelAccent(rawValue: defaults.string(forKey: Keys.accent) ?? "") ?? .system
        density = PanelDensity(rawValue: defaults.string(forKey: Keys.density) ?? "") ?? .standard
        if !defaults.bool(forKey: Keys.added13) {
            hidden.formUnion(Self.defaultHidden)
            // Caffeine used to be the "Keep awake" part of Utilities: keep it off for those who hid it.
            if (defaults.stringArray(forKey: Keys.hiddenParts) ?? []).contains("keepAwake") { hidden.insert(.caffeine) }
            defaults.set(hidden.map(\.rawValue).sorted(), forKey: Keys.hidden)
            defaults.set(true, forKey: Keys.added13)
        }
    }

    /// Saved order with unknown entries dropped, duplicates removed and new sections appended.
    static func normalized(_ saved: [PanelSection]) -> [PanelSection] {
        var seen = Set<PanelSection>()
        var out = saved.filter { defaultOrder.contains($0) && seen.insert($0).inserted }
        // A section added in a newer version goes after the one it follows by default.
        for (i, s) in defaultOrder.enumerated() where !seen.contains(s) {
            let after = defaultOrder[..<i].last { out.contains($0) }
            out.insert(s, at: after.flatMap { out.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
            seen.insert(s)
        }
        return out
    }

    var visibleSections: [PanelSection] { order.filter { !hidden.contains($0) } }

    func isShown(_ s: PanelSection) -> Bool { !hidden.contains(s) }
    func setShown(_ s: PanelSection, _ on: Bool) {
        if on { hidden.remove(s) } else { hidden.insert(s) }
        defaults.set(hidden.map(\.rawValue).sorted(), forKey: Keys.hidden)
    }

    func isShown(_ p: PanelPart) -> Bool { !hiddenParts.contains(p) }
    func setShown(_ p: PanelPart, _ on: Bool) {
        if on { hiddenParts.remove(p) } else { hiddenParts.insert(p) }
        defaults.set(hiddenParts.map(\.rawValue).sorted(), forKey: Keys.hiddenParts)
    }

    func isExpanded(_ s: PanelSection) -> Bool { !collapsed.contains(s) }
    func setExpanded(_ s: PanelSection, _ on: Bool) {
        if on { collapsed.remove(s) } else { collapsed.insert(s) }
        defaults.set(collapsed.map(\.rawValue).sorted(), forKey: Keys.collapsed)
    }

    /// Moves a section one place up (-1) or down (+1).
    func move(_ s: PanelSection, by delta: Int) {
        guard let i = order.firstIndex(of: s) else { return }
        let j = i + delta
        guard order.indices.contains(j) else { return }
        order.swapAt(i, j)
        defaults.set(order.map(\.rawValue), forKey: Keys.order)
    }

    func resetLayout() {
        order = Self.defaultOrder
        hidden = Self.defaultHidden
        hiddenParts = []
        collapsed = [.bluetooth]
        glass = .regular
        accent = .system
        density = .standard
        defaults.set(hidden.map(\.rawValue).sorted(), forKey: Keys.hidden)
        for k in [Keys.order, Keys.collapsed, Keys.hiddenParts] { defaults.removeObject(forKey: k) }
        defaults.set(false, forKey: Keys.legacyBluetoothExpanded)
    }
}
