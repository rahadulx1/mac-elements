import Foundation
import SystemStatsKit

/// Samples system stats only while something needs them: a metric shown in the menu bar, or the panel open.
@MainActor
final class StatsController: ObservableObject {
    static let shared = StatsController()

    @Published private(set) var snapshot = SystemSnapshot()
    @Published private(set) var selected: Set<Metric>
    private let sampler = SystemSampler()
    private var timer: Timer?
    private var panelVisible = false
    private let defaultsKey = "menubarStats"

    private init() {
        let raw = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
        selected = Set(raw.compactMap(Metric.init(rawValue:)))
        updateTimer()
    }

    func isSelected(_ m: Metric) -> Bool { selected.contains(m) }

    func setSelected(_ m: Metric, _ on: Bool) {
        if on { selected.insert(m) } else { selected.remove(m) }
        UserDefaults.standard.set(selected.map(\.rawValue).sorted(), forKey: defaultsKey)
        updateTimer()
    }

    func setPanelVisible(_ visible: Bool) {
        panelVisible = visible
        updateTimer()
    }

    private func updateTimer() {
        let needed = !selected.isEmpty || panelVisible
        if needed && timer == nil {
            _ = sampler.sample() // fresh CPU baseline, so the first value covers a short, recent window
            let t = Timer(fire: Date().addingTimeInterval(0.7), interval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !needed {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() { snapshot = sampler.sample() }

    /// Re-reads free disk space immediately (the sampler otherwise refreshes it every 30 s), e.g. after a clean.
    func refreshStorage() {
        sampler.forceStorageRefresh()
        tick()
    }
}
