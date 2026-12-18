import Foundation

public enum Scanner {
    /// Catalog items for `c`, sized (allocated bytes, concurrently) and sorted largest first.
    /// Items without paths (placeholders) keep `size == nil`.
    public static func scan(_ c: CategoryID, _ ctx: ScanContext) -> [CleanItem] {
        var items = Catalog.items(c, ctx)
        let paths = items.map(\.paths)
        let sizes = SizeBox(count: items.count)
        DispatchQueue.concurrentPerform(iterations: items.count) { i in
            guard !paths[i].isEmpty else { return }
            sizes.set(i, paths[i].reduce(0) { $0 &+ allocatedSize(of: $1) })
        }
        for i in items.indices { items[i].size = sizes.get(i) }
        return items.sorted { a, b in
            let sa = a.size ?? 0, sb = b.size ?? 0
            if sa != sb { return sa > sb }
            return a.title != b.title ? a.title < b.title : a.id < b.id
        }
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
