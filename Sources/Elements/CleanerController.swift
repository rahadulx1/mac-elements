import AppKit
import CleanerKit
import Foundation

/// Drives the Cleaner page: scans every category concurrently off the main thread (results arrive per
/// category), keeps the selection, and runs `Cleaner.clean` with a fresh running-app check.
@MainActor
final class CleanerController: ObservableObject {
    static let shared = CleanerController()

    enum Phase { case idle, scanning, cleaning, done(CleanReport) }

    @Published private(set) var phase: Phase = .idle
    /// Filled per category as each one finishes.
    @Published private(set) var results: [CategoryID: [CleanItem]] = [:]
    /// Categories still being scanned (spinner).
    @Published private(set) var pending: Set<CategoryID> = []
    /// Item ids. Seeded from `defaultSelected && disabledReason == nil`.
    @Published var selected: Set<String> = []
    @Published private(set) var hasFullDiskAccess: Bool
    /// True once a scan has started, so the page can tell "not scanned yet" from "nothing found".
    @Published private(set) var hasScanned = false
    /// The last clean's report; kept through the rescan that follows it.
    @Published private(set) var lastReport: CleanReport?
    /// Whether the last run was a Preview (nothing deleted; `lastReport.preview` lists what would go).
    @Published private(set) var lastRunWasPreview = false
    /// Live progress while cleaning; nil otherwise.
    @Published private(set) var progress: CleanProgress?
    /// Menu bar quick clean: Clean was clicked and its scan is running; the clean starts when it ends.
    @Published private(set) var quickPending = false
    /// The last quick clean's scan found nothing to delete.
    @Published private(set) var quickFoundNothing = false

    enum Schedule: String, CaseIterable, Identifiable {
        case off, weekly, monthly
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var days: Double? { self == .weekly ? 7 : self == .monthly ? 30 : nil }
    }
    /// Automatic quick clean in the background.
    @Published var schedule: Schedule {
        didSet { UserDefaults.standard.set(schedule.rawValue, forKey: "cleaner.schedule"); startSchedule() }
    }
    @Published private(set) var lastAutoClean: Date?
    private var scheduleTimer: Timer?
    private var scheduledRun = false
    /// Items whose app was open at Clean time; cleaned automatically once that app quits.
    @Published private(set) var waiting: [CleanItem] = []
    private var waitObserver: NSObjectProtocol?
    private var waitTimer: Timer?
    private var waitCleaning = false

    /// Bumped on every scan and on cancel; results from an older scan are dropped.
    private var generation = 0
    private var cancelFlag: CancelFlag?

    private init() {
        hasFullDiskAccess = Scanner.fullDiskAccessGranted(home: FileManager.default.homeDirectoryForCurrentUser)
        schedule = Schedule(rawValue: UserDefaults.standard.string(forKey: "cleaner.schedule") ?? "") ?? .off
        lastAutoClean = UserDefaults.standard.object(forKey: "cleaner.lastAuto") as? Date
    }

    // MARK: - Scheduled clean

    /// Checks a few minutes after launch, then every 6 hours, whether a scheduled clean is due.
    func startSchedule() {
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        guard schedule != .off else { return }
        if lastAutoClean == nil { lastAutoClean = Date(); UserDefaults.standard.set(lastAutoClean, forKey: "cleaner.lastAuto") }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.runScheduledIfDue() } }
        t.tolerance = 1800
        RunLoop.main.add(t, forMode: .common)
        scheduleTimer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { MainActor.assumeIsolated { self.runScheduledIfDue() } }
    }

    var nextAutoClean: Date? {
        guard let days = schedule.days else { return nil }
        return (lastAutoClean ?? Date()).addingTimeInterval(days * 86_400)
    }

    private func runScheduledIfDue() {
        guard let next = nextAutoClean, Date() >= next, !isScanning, !isCleaning else { return }
        lastAutoClean = Date()
        UserDefaults.standard.set(lastAutoClean, forKey: "cleaner.lastAuto")
        scheduledRun = true
        quickClean()
    }

    // MARK: - Menu bar quick clean

    /// One click: scan every category, then clean what's selected by default (the same safe default
    /// selection the Cleaner page starts with) as soon as the scan ends.
    func quickClean() {
        guard !isScanning, !isCleaning else { return }
        quickFoundNothing = false
        quickPending = true
        scan()
    }

    func cancelQuickClean() {
        quickPending = false
        if isScanning { cancelScan() }
    }

    var isScanning: Bool { if case .scanning = phase { return true }; return false }
    var isCleaning: Bool { if case .cleaning = phase { return true }; return false }

    /// Items that would be cleaned: selected and not disabled.
    var selectedItems: [CleanItem] {
        CategoryID.allCases.flatMap { results[$0] ?? [] }
            .filter { selected.contains($0.id) && $0.disabledReason == nil }
    }

    var selectedBytes: UInt64 { selectedItems.reduce(0) { $0 &+ ($1.size ?? 0) } }

    func refreshFullDiskAccess() {
        hasFullDiskAccess = Scanner.fullDiskAccessGranted(home: FileManager.default.homeDirectoryForCurrentUser)
    }

    func scan() { startScan(keepReport: false) }

    private func startScan(keepReport: Bool) {
        guard !isScanning, !isCleaning else { return }
        cancelFlag?.cancel()
        generation += 1
        let gen = generation
        let flag = CancelFlag()
        cancelFlag = flag
        if !keepReport { lastReport = nil }
        refreshFullDiskAccess()
        results = [:]
        selected = []
        pending = Set(CategoryID.allCases)
        hasScanned = true
        phase = .scanning

        let env = CleanerEnvironment.live()
        let fda = hasFullDiskAccess
        Task.detached(priority: .userInitiated) { [self] in
            let runner = ProcessRunner()
            let ctx = ScanContext(env: env, hasFullDiskAccess: fda, running: RunningSet.live(),
                                  installedApps: InstalledApps.inventory(env: env, runner: runner),
                                  casks: CaskIndex.load(home: env.home), runner: runner)
            await withTaskGroup(of: Void.self) { group in
                for c in CategoryID.allCases {
                    group.addTask {
                        guard !flag.isCancelled else { return }
                        let items = Scanner.scan(c, ctx)
                        await self.publish(c, items, gen)
                    }
                }
            }
            await self.finishScan(gen)
        }
    }

    private func publish(_ c: CategoryID, _ items: [CleanItem], _ gen: Int) {
        guard gen == generation else { return }
        results[c] = items
        pending.remove(c)
        for item in items where item.defaultSelected && item.disabledReason == nil {
            selected.insert(item.id)
        }
    }

    private func finishScan(_ gen: Int) {
        guard gen == generation else { return }
        pending = []
        phase = lastReport.map(Phase.done) ?? .idle
        if quickPending {
            quickPending = false
            if selectedItems.isEmpty { quickFoundNothing = true; scheduledRun = false } else { clean() }
        }
    }

    func cancelScan() {
        guard isScanning else { return }
        quickPending = false
        scheduledRun = false
        cancelFlag?.cancel()
        generation += 1
        pending = []
        phase = .idle
    }

    /// Call after the user confirmed. Cleans the selected, enabled items, then refreshes storage and rescans.
    /// With `preview` nothing is touched: the report lists what would be removed.
    func clean(preview: Bool = false) {
        guard !isScanning, !isCleaning else { return }
        let items = selectedItems
        guard !items.isEmpty else { return }
        phase = .cleaning
        lastReport = nil
        progress = CleanProgress(done: 0, total: items.count, current: "", freedBytes: 0)

        let env = CleanerEnvironment.live()
        let fda = hasFullDiskAccess
        let dryRun = preview || Cleaner.dryRunRequested
        lastRunWasPreview = dryRun

        Task.detached(priority: .userInitiated) { [self] in
            // Fresh running check at clean time, not the scan-time one.
            let ctx = ScanContext(env: env, hasFullDiskAccess: fda, running: RunningSet.live(),
                                  runner: ProcessRunner(timeout: 1800))
            let report = Cleaner.clean(items, ctx: ctx, rules: PathRules(env: env), dryRun: dryRun,
                                       progress: { p in
                                           // In order, on the main thread.
                                           DispatchQueue.main.async { MainActor.assumeIsolated { self.progress = p } }
                                       })
            await self.finishClean(report, rescan: !dryRun)
        }
    }

    private func finishClean(_ report: CleanReport, rescan: Bool) {
        progress = nil
        lastReport = report
        if scheduledRun {
            scheduledRun = false
            if report.freedBytes > 0 {
                Notifier.shared.post(id: "cleaner.scheduled", title: "Elements cleaned your Mac",
                                     body: "Scheduled clean freed \(ByteCountFormatter.string(fromByteCount: Int64(report.freedBytes), countStyle: .file)).",
                                     action: .page(.cleaner))
            }
        }
        if rescan { addWaiting(report.deferred) }
        phase = .done(report)
        guard rescan else { return }   // a preview changed nothing
        StatsController.shared.refreshStorage()
        startScan(keepReport: true)
    }

    // MARK: - Waiting for open apps to quit

    /// Display name of an item's owner ("Google Chrome", "brew").
    nonisolated static func ownerName(_ owner: Owner?) -> String {
        switch owner {
        case .bundleID(let id):
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            }
            return id
        case .process(let name): return name
        case nil: return "an app"
        }
    }

    /// Waiting items grouped by owner: (name, bytes), largest first.
    var waitingGroups: [(name: String, bytes: UInt64)] {
        var sums: [String: UInt64] = [:]
        for item in waiting { sums[Self.ownerName(item.owner), default: 0] &+= item.size ?? 0 }
        return sums.map { ($0.key, $0.value) }.sorted { $0.bytes > $1.bytes }
    }

    private func addWaiting(_ items: [CleanItem]) {
        guard !items.isEmpty else { return }
        let known = Set(waiting.map(\.id))
        waiting += items.filter { !known.contains($0.id) }
        startWaitWatch()
    }

    /// App quits arrive as notifications; command-line owners (brew, node) are polled.
    private func startWaitWatch() {
        if waitObserver == nil {
            waitObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                // A moment's grace, so an app that relaunches right away keeps its cache.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    MainActor.assumeIsolated { self?.cleanWaitingIfQuit() }
                }
            }
        }
        if waitTimer == nil {
            let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.cleanWaitingIfQuit() }
            }
            t.tolerance = 3
            RunLoop.main.add(t, forMode: .common)
            waitTimer = t
        }
    }

    private func stopWaitWatchIfDone() {
        guard waiting.isEmpty else { return }
        if let o = waitObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        waitObserver = nil
        waitTimer?.invalidate()
        waitTimer = nil
    }

    /// Cleans the waiting items whose app has quit (the cleaner re-checks the rules and running state).
    private func cleanWaitingIfQuit() {
        guard !waiting.isEmpty, !waitCleaning, !isCleaning else { return }
        waitCleaning = true
        let items = waiting
        let env = CleanerEnvironment.live()
        let fda = hasFullDiskAccess
        Task.detached(priority: .utility) { [self] in
            let running = RunningSet.live()
            let ready = items.filter { !running.isRunning($0.owner) }
            var report = CleanReport()
            if !ready.isEmpty {
                let ctx = ScanContext(env: env, hasFullDiskAccess: fda, running: running,
                                      runner: ProcessRunner(timeout: 1800))
                report = Cleaner.clean(ready, ctx: ctx, rules: PathRules(env: env), dryRun: false)
            }
            let readyIDs = Set(ready.map(\.id)), stillWaiting = Set(report.deferred.map(\.id))
            let result = report
            await MainActor.run {
                self.waitCleaning = false
                self.waiting.removeAll { readyIDs.contains($0.id) && !stillWaiting.contains($0.id) }
                if !ready.isEmpty {
                    var r = self.lastReport ?? CleanReport()
                    r.freedBytes &+= result.freedBytes
                    r.skipped += result.skipped
                    self.lastReport = r
                    if case .done = self.phase { self.phase = .done(r) }
                    StatsController.shared.refreshStorage()
                }
                self.stopWaitWatchIfDone()
            }
        }
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}

/// Checked before each category starts; set by `cancelScan()` (and by a newer scan).
private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}
