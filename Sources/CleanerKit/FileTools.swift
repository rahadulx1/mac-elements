import CryptoKit
import Foundation

/// A user file found by the Storage tools.
public struct FoundFile: Sendable, Hashable, Identifiable {
    public let url: URL
    public let size: UInt64
    /// Latest of modified and opened.
    public let lastUsed: Date
    public var id: String { url.path }

    public init(url: URL, size: UInt64, lastUsed: Date) {
        self.url = url; self.size = size; self.lastUsed = lastUsed
    }
}

/// Large/old file and duplicate search in the user's own folders. Read-only: callers move what the user picks
/// to the Trash. Hidden files, symlinks, app bundles and other packages (Photos libraries, projects) are
/// skipped, as are iCloud files that aren't downloaded.
public enum FileFinder {
    /// Downloads, Desktop, Documents, Movies, Music, Pictures.
    public static func defaultRoots(home: URL) -> [URL] {
        ["Downloads", "Desktop", "Documents", "Movies", "Music", "Pictures"].map { home / $0 }
    }

    private static let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isPackageKey, .isDirectoryKey,
                                                 .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey,
                                                 .contentAccessDateKey, .fileResourceIdentifierKey,
                                                 .ubiquitousItemDownloadingStatusKey]

    /// Every regular file under `roots` with its size and last use; `fileID` dedupes hard links.
    static func walk(_ roots: [URL], isCancelled: () -> Bool,
                     _ visit: (FoundFile, _ fileID: AnyHashable?) -> Void) {
        let fm = FileManager.default
        for root in roots {
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in e {
                if isCancelled() { return }
                guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isSymbolicLink == true { continue }
                if v.isPackage == true { e.skipDescendants(); continue }
                guard v.isRegularFile == true else { continue }
                if let status = v.ubiquitousItemDownloadingStatus, status != .current { continue }
                let size = UInt64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
                let used = max(v.contentModificationDate ?? .distantPast, v.contentAccessDate ?? .distantPast)
                visit(FoundFile(url: url, size: size, lastUsed: used), v.fileResourceIdentifier.map { AnyHashable($0 as! NSObject) })
            }
        }
    }

    /// Files of at least `largeSize`, plus files of at least `oldMinSize` not used for `oldAge`. Largest first.
    public static func largeAndOld(roots: [URL], largeSize: UInt64 = 500_000_000, oldAge: TimeInterval = 365 * 86_400,
                                   oldMinSize: UInt64 = 10_000_000, now: Date = Date(),
                                   isCancelled: () -> Bool = { false }) -> [FoundFile] {
        var out: [FoundFile] = []
        let cutoff = now.addingTimeInterval(-oldAge)
        walk(roots, isCancelled: isCancelled) { f, _ in
            if f.size >= largeSize || (f.size >= oldMinSize && f.lastUsed < cutoff) { out.append(f) }
        }
        return out.sorted { $0.size > $1.size }
    }

    /// Groups of files with identical contents (at least `minSize`), biggest waste first. In each group the
    /// oldest file comes first. Compares sizes, then the first 64 KB, then a full SHA-256.
    public static func duplicates(roots: [URL], minSize: UInt64 = 1_000_000,
                                  isCancelled: () -> Bool = { false }) -> [[FoundFile]] {
        var bySize: [UInt64: [FoundFile]] = [:]
        var seenIDs = Set<AnyHashable>()
        walk(roots, isCancelled: isCancelled) { f, fileID in
            let exact = UInt64((try? f.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            guard exact >= minSize else { return }
            if let fileID, !seenIDs.insert(fileID).inserted { return } // hard link to a file already listed
            bySize[exact, default: []].append(f)
        }
        var groups: [[FoundFile]] = []
        for (_, same) in bySize where same.count > 1 {
            if isCancelled() { return [] }
            let byHead = Dictionary(grouping: same) { hash($0.url, limit: 65_536) ?? $0.id }
            for (_, heads) in byHead where heads.count > 1 {
                let byFull = Dictionary(grouping: heads) { hash($0.url, limit: nil) ?? $0.id }
                for (_, g) in byFull where g.count > 1 {
                    groups.append(g.sorted { $0.lastUsed < $1.lastUsed })
                }
            }
        }
        func waste(_ g: [FoundFile]) -> UInt64 { g.dropFirst().reduce(0) { $0 + $1.size } }
        return groups.sorted { waste($0) > waste($1) }
    }

    /// SHA-256 of the first `limit` bytes (all of it when nil), read in 1 MB chunks.
    static func hash(_ url: URL, limit: Int?) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        var remaining = limit ?? Int.max
        while remaining > 0 {
            let chunk = autoreleasepool { (try? h.read(upToCount: min(1_048_576, remaining))) ?? nil }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
            remaining -= chunk.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Finds an app's own files in the user's Library, for removing the app with its settings and caches.
public enum AppUninstaller {
    /// Why this app can't be removed, or nil.
    public static func refusal(app: URL, env: CleanerEnvironment) -> String? {
        guard app.pathExtension.lowercased() == "app" else { return "Not an app." }
        let path = app.resolvingSymlinksInPath().path
        if path.hasPrefix("/System/") { return "macOS system apps can't be removed." }
        guard let bundle = Bundle(url: app), let id = bundle.bundleIdentifier else { return "This app has no bundle identifier." }
        if id.hasPrefix("com.apple.") { return "Apple apps are left alone." }
        if id == env.ownBundleID { return "Elements can't remove itself." }
        guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            return "This app was installed for all users; remove it in Finder (it asks for your password)."
        }
        return nil
    }

    /// Existing settings, caches, containers, logs and launch agents of the app with `bundleID`. Folders named
    /// after the app count only when the name matches exactly (`names`: its file, bundle and executable names).
    public static func relatedFiles(bundleID: String, names: [String], env: CleanerEnvironment) -> [URL] {
        let lib = env.home / "Library"
        let fm = FileManager.default
        let id = bundleID
        let lowerID = id.lowercased()
        let safeNames = Set(names.filter { $0.count >= 3 && !$0.lowercased().hasPrefix("com.apple") })
        var out: [URL] = []
        func add(_ url: URL) { if fm.fileExists(atPath: url.path) { out.append(url) } }

        for dir in ["Application Support", "Caches", "Containers", "Application Scripts", "HTTPStorages", "WebKit", "Logs"] {
            add(lib / dir / id)
        }
        for name in safeNames {
            for dir in ["Application Support", "Caches", "Logs"] { add(lib / dir / name) }
        }
        add(lib / "Preferences" / "\(id).plist")
        add(lib / "Saved Application State" / "\(id).savedState")
        add(lib / "HTTPStorages" / "\(id).binarycookies")
        add(lib / "Cookies" / "\(id).binarycookies")
        for name in entries(lib / "Preferences/ByHost") where name.lowercased().hasPrefix(lowerID + ".") {
            add(lib / "Preferences/ByHost" / name)
        }
        for name in entries(lib / "LaunchAgents") where name.lowercased().hasPrefix(lowerID) && name.hasSuffix(".plist") {
            add(lib / "LaunchAgents" / name)
        }
        // Team-prefixed shared containers: "ABCDE12345.com.vendor.app" (never Apple's "group.com.apple...").
        for name in entries(lib / "Group Containers") where name.lowercased().hasSuffix("." + lowerID) {
            add(lib / "Group Containers" / name)
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// The app's bundle id plus the names its folders may use.
    public static func identity(of app: URL) -> (id: String, names: [String])? {
        guard let bundle = Bundle(url: app), let id = bundle.bundleIdentifier else { return nil }
        let info = bundle.infoDictionary ?? [:]
        var names = [app.deletingPathExtension().lastPathComponent]
        for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
            if let v = info[key] as? String, !v.isEmpty { names.append(v) }
        }
        return (id, Array(Set(names)))
    }
}
