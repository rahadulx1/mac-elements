import AppKit
import CleanerKit

/// The Storage page's tools: large & old files, duplicates, and removing an app with its files.
/// Everything removed goes to the Trash, so it can be put back.
@MainActor
final class StorageController: ObservableObject {
    static let shared = StorageController()

    // Large & old
    @Published private(set) var largeOld: [FoundFile] = []
    @Published private(set) var scanningLargeOld = false
    @Published private(set) var largeOldScanned = false
    @Published var largeOldSelected: Set<String> = []
    /// What counts as a large file, in MB (typed on the page).
    @Published var largeMB: Int = UserDefaults.standard.object(forKey: "storage.largeMB") as? Int ?? 500 {
        didSet { UserDefaults.standard.set(largeMB, forKey: "storage.largeMB") }
    }

    // Duplicates
    @Published private(set) var duplicates: [[FoundFile]] = []
    @Published private(set) var scanningDuplicates = false
    @Published private(set) var duplicatesScanned = false
    @Published var duplicatesSelected: Set<String> = []

    // Uninstaller
    struct Related: Identifiable, Equatable { let url: URL; let size: UInt64; var id: String { url.path } }
    @Published private(set) var app: URL?
    @Published private(set) var appSize: UInt64 = 0
    @Published private(set) var related: [Related] = []
    @Published var relatedSelected: Set<String> = []
    @Published private(set) var appProblem: String?
    @Published private(set) var installedApps: [URL] = []

    @Published private(set) var message: String?
    private var cancelled = Cancel()

    final class Cancel: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return flag }
        func set() { lock.lock(); flag = true; lock.unlock() }
    }

    /// Stops a running search (leaving the page frees the work).
    func cancel() {
        cancelled.set()
        cancelled = Cancel()
        scanningLargeOld = false
        scanningDuplicates = false
    }

    func scanLargeOld() {
        guard !scanningLargeOld else { return }
        scanningLargeOld = true
        message = nil
        let roots = FileFinder.defaultRoots(home: FileManager.default.homeDirectoryForCurrentUser)
        let c = cancelled
        let large = UInt64(max(1, largeMB)) * 1_000_000
        Task.detached(priority: .utility) {
            let found = FileFinder.largeAndOld(roots: roots, largeSize: large, isCancelled: { c.isSet })
            await MainActor.run {
                guard !c.isSet else { return }
                self.largeOld = found
                self.largeOldSelected = []
                self.scanningLargeOld = false
                self.largeOldScanned = true
            }
        }
    }

    func scanDuplicates() {
        guard !scanningDuplicates else { return }
        scanningDuplicates = true
        message = nil
        let roots = FileFinder.defaultRoots(home: FileManager.default.homeDirectoryForCurrentUser)
        let c = cancelled
        Task.detached(priority: .utility) {
            let groups = FileFinder.duplicates(roots: roots, isCancelled: { c.isSet })
            await MainActor.run {
                guard !c.isSet else { return }
                self.duplicates = groups
                // Keep the oldest copy of each; tick the rest.
                self.duplicatesSelected = Set(groups.flatMap { $0.dropFirst().map(\.id) })
                self.scanningDuplicates = false
                self.duplicatesScanned = true
            }
        }
    }

    func trashLargeOld() {
        let urls = largeOld.filter { largeOldSelected.contains($0.id) }.map(\.url)
        let done = trash(urls)
        largeOld.removeAll { done.contains($0.url) }
        largeOldSelected.subtract(done.map(\.path))
    }

    func trashDuplicates() {
        // Never all copies of a group, whatever is ticked.
        var urls: [URL] = []
        for g in duplicates {
            let picked = g.filter { duplicatesSelected.contains($0.id) }
            urls += (picked.count == g.count ? Array(picked.dropFirst()) : picked).map(\.url)
        }
        let done = trash(urls)
        duplicates = duplicates.map { $0.filter { !done.contains($0.url) } }.filter { $0.count > 1 }
        duplicatesSelected.subtract(done.map(\.path))
    }

    // MARK: - Uninstaller

    func loadInstalledApps() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        Task.detached(priority: .utility) {
            var apps: [URL] = []
            for dir in [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")] {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
                apps += names.filter { $0.hasSuffix(".app") }.map { dir.appending(path: $0) }
            }
            let env = CleanerEnvironment.live()
            let removable = apps.filter { AppUninstaller.refusal(app: $0, env: env) == nil }
                .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
            await MainActor.run { self.installedApps = removable }
        }
    }

    func choose(app url: URL) {
        app = url
        related = []
        relatedSelected = []
        message = nil
        let env = CleanerEnvironment.live()
        appProblem = AppUninstaller.refusal(app: url, env: env)
        guard appProblem == nil, let ident = AppUninstaller.identity(of: url) else { return }
        Task.detached(priority: .userInitiated) {
            let files = AppUninstaller.relatedFiles(bundleID: ident.id, names: ident.names, env: env)
            let items = files.map { Related(url: $0, size: allocatedSize(of: $0)) }.sorted { $0.size > $1.size }
            let size = allocatedSize(of: url)
            await MainActor.run {
                guard self.app == url else { return }
                self.appSize = size
                self.related = items
                self.relatedSelected = Set(items.map(\.id))
            }
        }
    }

    func clearApp() { app = nil; related = []; appProblem = nil }

    var appIsRunning: Bool {
        guard let id = app.flatMap({ Bundle(url: $0)?.bundleIdentifier }) else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    func quitApp() {
        guard let id = app.flatMap({ Bundle(url: $0)?.bundleIdentifier }) else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
        objectWillChange.send()
    }

    func uninstall() {
        guard let app, appProblem == nil, !appIsRunning else { return }
        let files = related.filter { relatedSelected.contains($0.id) }.map(\.url)
        let name = app.deletingPathExtension().lastPathComponent
        let freed = appSize + related.filter { relatedSelected.contains($0.id) }.reduce(0) { $0 + $1.size }
        let done = trash([app] + files)
        if done.contains(app) {
            message = "Moved \(name) and \(done.count - 1) related item(s) to the Trash (\(CleanerPage.format(freed)))."
            clearApp()
            installedApps.removeAll { $0 == app }
            StatsController.shared.refreshStorage()
        }
    }

    /// Moves to the Trash; returns what moved. Failures are reported in `message`.
    private func trash(_ urls: [URL]) -> [URL] {
        var moved: [URL] = []
        var failed = 0
        for u in urls {
            if (try? FileManager.default.trashItem(at: u, resultingItemURL: nil)) != nil { moved.append(u) } else { failed += 1 }
        }
        if failed > 0 { message = "\(failed) item(s) couldn't be moved to the Trash." }
        else if !moved.isEmpty { message = "Moved \(moved.count) item(s) to the Trash. Empty the Trash to free the space." }
        if !moved.isEmpty { StatsController.shared.refreshStorage() }
        return moved
    }
}
