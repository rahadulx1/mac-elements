import AppKit
import SystemStatsKit

/// Samples system stats only while something needs them: a metric shown in the menu bar, or the panel open.
@MainActor
final class StatsController: ObservableObject {
    static let shared = StatsController()

    /// One metric as drawn in the menu bar. Network carries two stacked lines (up, down).
    struct LabelItem: Hashable {
        let metric: Metric
        let text: String
        var text2: String?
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

    /// What a reading must include: the menu bar's metrics, or everything while the panel shows them all.
    private var needed: Set<Metric> { panelVisible ? Set(Metric.allCases) : selected }

    func setInterval(_ seconds: Double) {
        guard Self.intervals.contains(seconds), seconds != interval else { return }
        interval = seconds
        UserDefaults.standard.set(seconds, forKey: intervalKey)
        timer?.invalidate()
        timer = nil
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
        let running = (!selected.isEmpty || panelVisible) && !paused
        if running && timer == nil {
            snapshot = sampler.sample(needed) // fresh CPU baseline, so the first value covers a short, recent window
            let t = Timer(fire: Date().addingTimeInterval(0.7), interval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            t.tolerance = interval * 0.25
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !running {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        snapshot = sampler.sample(needed)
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
        let values = Dictionary(uniqueKeysWithValues: Metric.allCases.map { ($0, StatsFormat.value($0, snapshot)) })
        if values != panelValues { panelValues = values }
    }

    /// Re-reads free disk space immediately (the sampler otherwise refreshes it every 30 s), e.g. after a clean.
    func refreshStorage() {
        sampler.forceStorageRefresh()
        tick()
    }
}
