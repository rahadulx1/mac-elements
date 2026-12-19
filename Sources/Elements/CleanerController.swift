import AppKit
import CleanerKit
import Foundation

/// Drives the Cleaner page: scans every category concurrently off the main thread (results arrive per
/// category), keeps the selection, and runs `Cleaner.clean` with a fresh running-app check.
@MainActor
final class CleanerController: ObservableObject {
    static let shared = CleanerController()

    enum Phase { case idle, scanning, cleaning, done(CleanReport) }

    nonisolated static let adminUnavailableReason = "Run the built app for admin items"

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
    /// Menu bar quick clean: Clean was clicked and a scan is running or done; the next click deletes.
    @Published private(set) var quickArmed = false
    /// Passwordless cleaning is set up and current (checked off the main thread).
    @Published private(set) var passwordlessReady = false

    /// Bumped on every scan and on cancel; results from an older scan are dropped.
    private var generation = 0
    private var cancelFlag: CancelFlag?

    /// `clean-admin.sh` inside the app bundle; nil when running from `swift run`.
    let adminScriptURL = Bundle.main.url(forResource: "clean-admin", withExtension: "sh")
    /// One-time passwordless setup script inside the app bundle.
    let installerURL = Bundle.main.url(forResource: "install-admin-helper", withExtension: "sh")

    private init() {
        hasFullDiskAccess = Scanner.fullDiskAccessGranted(home: FileManager.default.homeDirectoryForCurrentUser)
        refreshPasswordless()
    }

    // MARK: - Passwordless cleaning

    func refreshPasswordless() {
        guard let script = adminScriptURL else { passwordlessReady = false; return }
        Task.detached(priority: .utility) { [self] in
            let ready = AdminHelper.isCurrent(bundledScript: script)
            await MainActor.run { self.passwordlessReady = ready }
        }
    }

    /// Removes the passwordless setup (asks for the password once).
    func removePasswordless() {
        guard let installer = installerURL else { return }
        Task.detached(priority: .userInitiated) { [self] in
            _ = AdminHelper.uninstall(installer: installer)
            await MainActor.run { self.refreshPasswordless() }
        }
    }

    // MARK: - Menu bar quick clean

    /// First click: scan everything (default selection). Second click, once the scan is done: clean.
    func quickClean() {
        guard !isScanning, !isCleaning else { return }
        if quickArmed {
            quickArmed = false
            clean()
        } else {
            quickArmed = true
            scan()
        }
    }

    func cancelQuickClean() {
        quickArmed = false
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

    var selectionNeedsAdmin: Bool { selectedItems.contains(where: Self.isAdmin) }

    nonisolated static func isAdmin(_ item: CleanItem) -> Bool {
        if case .deleteSnapshot = item.action { return true }
        return item.needsAdmin
    }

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
        let adminAvailable = adminScriptURL != nil
        Task.detached(priority: .userInitiated) { [self] in
            let runner = ProcessRunner()
            let ctx = ScanContext(env: env, hasFullDiskAccess: fda, running: RunningSet.live(),
                                  installedBundleIDs: InstalledApps.collect(env: env, runner: runner),
                                  runner: runner)
            await withTaskGroup(of: Void.self) { group in
                for c in CategoryID.allCases {
                    group.addTask {
                        guard !flag.isCancelled else { return }
                        var items = Scanner.scan(c, ctx)
                        if !adminAvailable {
                            for i in items.indices where Self.isAdmin(items[i]) && items[i].disabledReason == nil {
                                items[i].disabledReason = Self.adminUnavailableReason
                            }
                        }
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
    }

    func cancelScan() {
        guard isScanning else { return }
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
        // A missing script makes Cleaner skip admin items ("admin script missing"); they're disabled anyway.
        let script = adminScriptURL ?? Bundle.main.bundleURL.appending(path: "Contents/Resources/clean-admin.sh")
        let installer = installerURL
        let dryRun = preview || Cleaner.dryRunRequested
        let hasSnapshots = items.contains { if case .deleteSnapshot = $0.action { return true }; return false }
        lastRunWasPreview = dryRun

        Task.detached(priority: .userInitiated) { [self] in
            let before = Self.volumeAvailable()
            // Fresh running check at clean time, not the scan-time one.
            let ctx = ScanContext(env: env, hasFullDiskAccess: fda, running: RunningSet.live(),
                                  runner: ProcessRunner(timeout: 1800))
            let admin: AdminRunner = installer.map { HelperAdminRunner(bundledScript: script, installer: $0) }
                ?? OsascriptAdminRunner()
            var report = Cleaner.clean(items, ctx: ctx, rules: PathRules(env: env), admin: admin,
                                       adminScript: script, dryRun: dryRun,
                                       progress: { p in
                                           // In order, on the main thread.
                                           DispatchQueue.main.async { MainActor.assumeIsolated { self.progress = p } }
                                       })
            // Snapshot sizes are unknown up front: credit whatever the volume gained beyond the known sizes.
            if hasSnapshots, !dryRun, let before, let after = Self.volumeAvailable(), after > before {
                let delta = UInt64(after - before)
                if delta > report.freedBytes { report.freedBytes = delta }
            }
            await self.finishClean(report, rescan: !dryRun)
        }
    }

    private func finishClean(_ report: CleanReport, rescan: Bool) {
        progress = nil
        lastReport = report
        phase = .done(report)
        guard rescan else { return }   // a preview changed nothing
        refreshPasswordless()
        StatsController.shared.refreshStorage()
        startScan(keepReport: true)
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    nonisolated private static func volumeAvailable() -> Int64? {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

/// Checked before each category starts; set by `cancelScan()` (and by a newer scan).
private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}
