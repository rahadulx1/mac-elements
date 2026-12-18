import Foundation

public enum Scanner {
    public static let runningReason = "Open — quit to clean"

    /// Catalog items for `c`, sized (allocated bytes, concurrently) and sorted largest first.
    /// Items without paths (placeholders) keep `size == nil`. Every item gets its owner; an item
    /// whose owner is running keeps its size but is disabled ("Open — quit to clean") and unchecked.
    public static func scan(_ c: CategoryID, _ ctx: ScanContext) -> [CleanItem] {
        var items = Catalog.items(c, ctx)
        let tools = ToolItems.items(c, ctx)
        if tools.contains(where: { $0.action == .command(tool: "brew", args: ["cleanup", "--prune=all", "-s"]) }) {
            let brewCache = ctx.env.home.appending(path: "Library/Caches/Homebrew").standardizedFileURL.path
            items.removeAll { $0.paths.contains { isUnder($0.standardizedFileURL.path, brewCache) } }
        }
        if tools.contains(where: { $0.action == .command(tool: "go", args: ["clean", "-modcache"]) }) {
            let mod = ctx.env.home.appending(path: "go/pkg/mod").standardizedFileURL.path
            items.removeAll { $0.paths.contains { isUnder($0.standardizedFileURL.path, mod) } }
        }
        items += tools
        let paths = items.map(\.paths)
        let presized = items.map { $0.size != nil }
        let sizes = SizeBox(count: items.count)
        DispatchQueue.concurrentPerform(iterations: items.count) { i in
            guard !paths[i].isEmpty, !presized[i] else { return }
            sizes.set(i, paths[i].reduce(0) { $0 &+ allocatedSize(of: $1) })
        }
        for i in items.indices {
            if items[i].size == nil { items[i].size = sizes.get(i) }
            if items[i].owner == nil, let first = paths[i].first {
                items[i].owner = Ownership.owner(forPath: first, env: ctx.env)
            }
            if ctx.running.isRunning(items[i].owner) {
                items[i].disabledReason = items[i].disabledReason ?? runningReason
                items[i].defaultSelected = false
            }
        }
        return items.sorted { a, b in
            let sa = a.size ?? 0, sb = b.size ?? 0
            if sa != sb { return sa > sb }
            return a.title != b.title ? a.title < b.title : a.id < b.id
        }
    }

    private static func isUnder(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    /// Full Disk Access probe: `~/Library/Safari` can be listed; or, when it doesn't exist,
    /// `~/Library/Mail` can be listed or doesn't exist either.
    public static func fullDiskAccessGranted(home: URL) -> Bool {
        func probe(_ rel: String) -> Bool? {
            let path = home.appending(path: rel).path
            var st = stat()
            guard lstat(path, &st) == 0 else { return nil }   // absent
            return (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil
        }
        if let safari = probe("Library/Safari") { return safari }
        return probe("Library/Mail") ?? true
    }
}

private final class SizeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UInt64?]
    init(count: Int) { values = Array(repeating: nil, count: count) }
    func set(_ i: Int, _ v: UInt64) { lock.lock(); values[i] = v; lock.unlock() }
    func get(_ i: Int) -> UInt64? { lock.lock(); defer { lock.unlock() }; return values[i] }
}
