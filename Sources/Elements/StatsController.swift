import Foundation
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
    /// What the menu bar shows (selected metrics, formatted).
    @Published private(set) var labelItems: [LabelItem] = []
    /// The panel's value column. Updated only while the panel is open.
    @Published private(set) var panelValues: [Metric: String] = [:]
    private let sampler = SystemSampler()
    private var timer: Timer?
    private var panelVisible = false
    private let defaultsKey = "menubarStats"
    private let intervalKey = "stats.interval"
    /// Seconds between readings.
    static let intervals: [Double] = [1, 2, 5]
    @Published private(set) var interval: Double

    private init() {
        let raw = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
        selected = Set(raw.compactMap(Metric.init(rawValue:)))
        let saved = UserDefaults.standard.double(forKey: intervalKey)
        interval = Self.intervals.contains(saved) ? saved : 2
        updateTimer()
        publish()
    }

    func isSelected(_ m: Metric) -> Bool { selected.contains(m) }

    func setSelected(_ m: Metric, _ on: Bool) {
        if on { selected.insert(m) } else { selected.remove(m) }
        UserDefaults.standard.set(selected.map(\.rawValue).sorted(), forKey: defaultsKey)
        updateTimer()
        publish()
    }

    func setInterval(_ seconds: Double) {
        guard Self.intervals.contains(seconds), seconds != interval else { return }
        interval = seconds
        UserDefaults.standard.set(seconds, forKey: intervalKey)
        timer?.invalidate()
        timer = nil
        updateTimer()
    }

    func setPanelVisible(_ visible: Bool) {
        panelVisible = visible
        updateTimer()
        publish()
    }

    private func updateTimer() {
        let needed = !selected.isEmpty || panelVisible
        if needed && timer == nil {
            _ = sampler.sample() // fresh CPU baseline, so the first value covers a short, recent window
            let t = Timer(fire: Date().addingTimeInterval(0.7), interval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            t.tolerance = interval * 0.25
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !needed {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        snapshot = sampler.sample()
        publish()
    }

    /// Assigns only on change: an unchanged @Published assignment still re-renders every observer.
    private func publish() {
        let items = Metric.allCases.filter(selected.contains).map { m -> LabelItem in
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
