import AppKit
import SystemStatsKit

/// Samples system stats only while something needs them: a metric shown in the menu bar, or the panel open.
@MainActor
final class StatsController: ObservableObject {
    static let shared = StatsController()

    /// One metric as drawn in the menu bar. Network carries two stacked lines (up, down).
    struct LabelItem: Hashable {
        /// nil for items that aren't system stats (a Bluetooth device's battery).
        let metric: Metric?
        let symbol: String
        let text: String
        var text2: String?

        init(metric: Metric?, symbol: String? = nil, text: String, text2: String? = nil) {
            self.metric = metric
            self.symbol = symbol ?? metric?.symbolName ?? "circle"
            self.text = text
            self.text2 = text2
        }
    }

    /// The latest reading. Not published: views observe the formatted values below, which change far less
    /// often, so SwiftUI re-lays out only when a visible number actually changes.
    private(set) var snapshot = SystemSnapshot()
    @Published private(set) var selected: Set<Metric>
    /// Left-to-right order in the menu bar (also the panel's list order).
    @Published private(set) var order: [Metric]
    /// What the menu bar shows (selected metrics, formatted).
    @Published private(set) var labelItems: [LabelItem] = []
    /// The panel's value column. Updated only while the panel is open.
    @Published private(set) var panelValues: [Metric: String] = [:]
    private let sampler = SystemSampler()
    private var timer: Timer?
    private var panelVisible = false
    /// Displays asleep or the user switched out: nobody can see the menu bar, so sampling stops.
    private var paused = false
    private let defaultsKey = "menubarStats"
    private let intervalKey = "stats.interval"
    private let orderKey = "stats.order"
    /// Seconds between readings.
    static let intervals: [Double] = [1, 2, 5]
    @Published private(set) var interval: Double
    /// The MacBook battery, read while the panel is open; nil on desktops.
    @Published private(set) var macBattery: MacBattery?
    /// Last readings for the panel's graphs (oldest first), kept while stats are sampled.
    private(set) var cpuHistory: [Double] = []
    private(set) var netHistory: [(down: Double, up: Double)] = []
    static let historyLength = 60
    private var timerInterval: Double = 0

    private init() {
        let raw = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
        selected = Set(raw.compactMap(Metric.init(rawValue:)))
        order = Self.normalized((UserDefaults.standard.stringArray(forKey: orderKey) ?? []).compactMap(Metric.init(rawValue:)))
        let saved = UserDefaults.standard.double(forKey: intervalKey)
        interval = Self.intervals.contains(saved) ? saved : 2
        let ws = NSWorkspace.shared.notificationCenter
        for (name, pause) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false),
                              (NSWorkspace.sessionDidResignActiveNotification, true),
                              (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setPaused(pause) }
            }
        }
        updateTimer()
        publish()
    }

    private func setPaused(_ on: Bool) {
        guard on != paused else { return }
        paused = on
        updateTimer()
    }

    /// Saved order with unknown entries and duplicates dropped and new metrics appended.
    static func normalized(_ saved: [Metric]) -> [Metric] {
        var seen = Set<Metric>()
        let kept = saved.filter { seen.insert($0).inserted }
        return kept + Metric.allCases.filter { !seen.contains($0) }
    }

    func isSelected(_ m: Metric) -> Bool { selected.contains(m) }

    func setSelected(_ m: Metric, _ on: Bool) {
        if on { selected.insert(m) } else { selected.remove(m) }
        UserDefaults.standard.set(selected.map(\.rawValue).sorted(), forKey: defaultsKey)
        if on, timer != nil {
            snapshot = sampler.sample(needed) // baseline for a rate (CPU, network) that wasn't being read
        }
        updateTimer()
        publish()
    }

    /// Moves a metric one place left/up (-1) or right/down (+1).
    func move(_ m: Metric, by delta: Int) {
        guard let i = order.firstIndex(of: m), order.indices.contains(i + delta) else { return }
        order.swapAt(i, i + delta)
        UserDefaults.standard.set(order.map(\.rawValue), forKey: orderKey)
        publish()
    }

    /// What a reading must include: the menu bar's metrics and the alerts', or everything while the panel is open.
    private var needed: Set<Metric> {
        selected.union(SystemAlerts.shared.metrics).union(lightingNeedsCPU ? [.cpu] : []).union(panelVisible ? panelMetrics : [])
    }

    /// What the open panel shows: the folded header needs CPU and memory; the list needs everything;
    /// the graphs need CPU and network.
    private var panelMetrics: Set<Metric> {
        let layout = PanelSettings.shared
        guard layout.isExpanded(.system) else { return [.cpu, .memory] }
        var m: Set<Metric> = layout.isShown(.statList) ? Set(Metric.allCases) : []
        if layout.isShown(.graphs) { m.formUnion([.cpu, .network]) }
        return m
    }

    /// The panel's System section folded, unfolded or changed its parts.
    func panelLayoutChanged() {
        guard panelVisible else { return }
        updateTimer()
        publish()
    }
    private var lightingNeedsCPU: Bool { LightingController.shared.showCPULoad }

    /// Called when an alert is switched on or off.
    func alertsChanged() { updateTimer() }

    func setInterval(_ seconds: Double) {
        guard Self.intervals.contains(seconds), seconds != interval else { return }
        interval = seconds
        UserDefaults.standard.set(seconds, forKey: intervalKey)
        updateTimer()
    }

    func setPanelVisible(_ visible: Bool) {
        guard visible != panelVisible else { return }
        panelVisible = visible
        if visible, timer != nil { snapshot = sampler.sample(needed) }
        updateTimer()
        publish()
    }

    private func updateTimer() {
        let running = (!needed.isEmpty || panelVisible) && !paused
        // Only alerts listening: a slow 30 s reading is plenty for minutes-long conditions.
        let seconds = (!selected.isEmpty || panelVisible || lightingNeedsCPU) ? interval : 30
        if let t = timer, !running || seconds != timerInterval {
            t.invalidate()
            timer = nil
        }
        guard running, timer == nil else { return }
        snapshot = sampler.sample(needed) // fresh CPU baseline, so the first value covers a short, recent window
        timerInterval = seconds
        let t = Timer(fire: Date().addingTimeInterval(0.7), interval: seconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = seconds * 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        snapshot = sampler.sample(needed)
        if let c = snapshot.cpuPercent { Self.push(&cpuHistory, c) }
        if let d = snapshot.downloadBytesPerSec, let u = snapshot.uploadBytesPerSec { Self.push(&netHistory, (d, u)) }
        SystemAlerts.shared.observe(snapshot)
        if let c = snapshot.cpuPercent { LightingController.shared.cpuChanged(c) }
        publish()
    }

    /// Assigns only on change: an unchanged @Published assignment still re-renders every observer.
    private func publish() {
        let items = order.filter(selected.contains).map { m -> LabelItem in
            if m == .network {
                let lines = StatsFormat.menuBarNetworkLines(snapshot)
                return LabelItem(metric: m, text: lines.up, text2: lines.down)
            }
            return LabelItem(metric: m, text: StatsFormat.menuBarValue(m, snapshot))
        }
        if items != labelItems { labelItems = items }
        guard panelVisible else { return }
        let layout = PanelSettings.shared
        let battery = layout.isExpanded(.system) && layout.isShown(.macBattery) ? MacBattery.read() : nil
        if battery != macBattery { macBattery = battery }
        let values = Dictionary(uniqueKeysWithValues: Metric.allCases.map { ($0, StatsFormat.value($0, snapshot)) })
        if values != panelValues { panelValues = values }
    }

    private static func push<T>(_ a: inout [T], _ v: T) {
        a.append(v)
        if a.count > historyLength { a.removeFirst(a.count - historyLength) }
    }

    /// Re-reads free disk space immediately (the sampler otherwise refreshes it every 30 s), e.g. after a clean.
    func refreshStorage() {
        sampler.forceStorageRefresh()
        tick()
    }
}
