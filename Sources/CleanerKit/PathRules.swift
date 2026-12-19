import Foundation

/// Decides whether a path may ever be deleted (or, for leftovers, trashed).
///
/// Every comparison is component-wise on a path whose PARENT is resolved with
/// `realpath` and whose leaf is kept as given (so a symlink leaf is judged, and
/// later removed, as a link). The denylist always wins.
public struct PathRules: Sendable {
    /// Where a rule's path starts.
    enum Base: Sendable { case home, root, tmp, volumes }

    /// One row of the allowlist. `components` may contain `"*"` (any one name) and
    /// `"<uid>"` (the user's uid). A target must be strictly below the row's path.
    struct Row: Sendable {
        var base: Base
        var path: String
        init(_ base: Base, _ path: String) { self.base = base; self.path = path }
    }

    /// The category roots (spec "Categories"; controller addendum). Strictly-below semantics.
    static let allowTable: [Row] = [
        // 1. User caches
        Row(.home, "Library/Caches"),
        Row(.home, "Library/Containers/*/Data/Library/Caches"),        // rule C
        Row(.home, "Library/Group Containers/*/Library/Caches"),       // rule C
        Row(.tmp, ""),
        Row(.home, "Library/Saved Application State"),
        Row(.home, ".cache"),                                           // XDG caches of CLI tools
        Row(.home, "Library/Application Support/Adobe/Common/Media Cache Files"),
        Row(.home, "Library/Application Support/Adobe/Common/Media Cache"),
        // 2. Logs
        Row(.home, "Library/Logs"),
        Row(.home, "Library/Application Support/CrashReporter"),
        // 3. Developer (Homebrew, Node.js, Python, Xcode & simulators, other)
        Row(.home, "Library/Developer/Xcode/DerivedData"),
        Row(.home, "Library/Developer/Xcode/Archives"),
        Row(.home, "Library/Developer/Xcode/iOS DeviceSupport"),
        Row(.home, "Library/Developer/Xcode/watchOS DeviceSupport"),
        Row(.home, "Library/Developer/Xcode/tvOS DeviceSupport"),
        Row(.home, "Library/Developer/Xcode/visionOS DeviceSupport"),
        Row(.home, "Library/Developer/Xcode/Products"),
        Row(.home, "Library/Developer/CoreSimulator/Caches"),
        Row(.home, "Library/Developer/CoreSimulator/Devices"),
        Row(.home, "Library/Developer/Xcode/UserData/Previews"),
        Row(.home, "Library/Developer/Xcode/DocumentationCache"),
        Row(.home, "Library/Developer/XCPGDevices"),
        Row(.home, "Library/Developer/XCTestDevices"),
        Row(.home, ".android/cache"),
        Row(.home, ".gradle/wrapper/dists"),
        Row(.home, ".nuget/packages"),
        Row(.home, ".npm/_cacache"),
        Row(.home, ".npm/_npx"),
        Row(.home, ".npm/_logs"),
        Row(.home, "Library/pnpm/store"),
        Row(.home, ".cargo/registry/cache"),
        Row(.home, ".cargo/registry/src"),
        Row(.home, ".cargo/git/checkouts"),
        Row(.home, "go/pkg/mod"),
        Row(.home, ".gradle/caches"),
        Row(.home, ".m2/repository"),
        Row(.home, ".bun/install/cache"),
        Row(.home, ".composer/cache"),
        // 5. Mail & Messages
        Row(.home, "Library/Containers/com.apple.mail/Data/Library/Mail Downloads"),
        Row(.home, "Library/Messages/Caches"),
        // 9. Trash
        Row(.home, ".Trash"),
        Row(.volumes, "*/.Trashes/<uid>"),
    ]

    /// Rule E: `~/Library/Application Support/<App>[/<a>[/<b>]]/<name>` (1 to 3 components below
    /// `<App>`) — the named dir itself and anything below it. Covers Chromium profiles.
    static let electronCacheNames: [String] = [
        "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache",
        "ShaderCache", "GrShaderCache", "Service Worker/CacheStorage", "Service Worker/ScriptCache",
        "CachedData", "CachedExtensionVSIXs", "Crashpad/completed", "logs",
        // Chromium's downloaded components, extensions and on-device models (re-fetched when needed).
        "component_crx_cache", "extensions_crx_cache", "optimization_guide_model_store",
    ]

    /// Global Constraints denylist. Also: any `*.app/Contents`, and the running app bundle.
    static let denyTable: [Row] = [
        Row(.root, "System"), Row(.root, "usr"), Row(.root, "bin"), Row(.root, "sbin"),
        Row(.root, "private/var/db"), Row(.root, "private/var/vm"), Row(.root, "Library/Apple"),
        Row(.home, "Library/Keychains"), Row(.home, "Library/Preferences"),
        Row(.home, "Library/Mobile Documents"), Row(.home, "Library/Application Support/MobileSync"),
        Row(.home, "Pictures"), Row(.home, "Documents"), Row(.home, "Desktop"),
        Row(.home, "Library/Application Support/Elements"),
    ]

    /// Leftover candidates (trash only): direct children of these; `plistOnly` restricts names.
    static let leftoverTable: [(path: String, plistOnly: Bool)] = [
        ("Library/Application Support", false), ("Library/Containers", false), ("Library/Caches", false),
        ("Library/Preferences", true), ("Library/Saved Application State", false),
        ("Library/HTTPStorages", false), ("Library/WebKit", false), ("Library/LaunchAgents", true),
    ]

    // MARK: - Resolved state

    /// Resolved simple roots (no wildcards); targets must be strictly below one.
    public var allowedRoots: [String]
    /// Resolved denied prefixes; a target equal to, below, or above one is refused.
    public var deniedPrefixes: [String]

    private var allowedPatterns: [[String]]        // wildcard rows, strictly below
    private var electronPatterns: [[String]]       // rule E, the dir itself or below
    private var leftoverParents: [(comps: [String], plistOnly: Bool)]
    private var allowedComps: [[String]]           // same as allowedRoots, as components
    private var deniedComps: [[String]]            // same as deniedPrefixes, as components
    private var leftoverDenied: [[String]]         // denylist minus ~/Library/Preferences
    private var home: [String]
    private var root: [String]                // resolved env.root
    private var ownBundleID: String

    /// `appBundle` is the running app, protected when it's an `.app` (injectable for tests).
    public init(env: CleanerEnvironment, appBundle: URL = Bundle.main.bundleURL) {
        let bases: [Base: [String]] = [
            .home: resolvedComponents(env.home.standardizedFileURL.path),
            .root: resolvedComponents(env.root.standardizedFileURL.path),
            .tmp: resolvedComponents(env.tmp.standardizedFileURL.path),
            .volumes: resolvedComponents(env.volumes.standardizedFileURL.path),
        ]
        let uid = String(env.uid)
        func build(_ row: Row) -> [String] {
            let rel = row.path.split(separator: "/").map { $0 == "<uid>" ? uid : String($0) }
            return bases[row.base]! + rel
        }

        // Denied: the literal (base-resolved) path, plus its full realpath if that differs
        // (a symlinked ~/Documents still protects its target).
        var denied: [[String]] = []
        var leftoverDenied: [[String]] = []
        let prefs = build(Row(.home, "Library/Preferences"))
        for row in Self.denyTable {
            let literal = build(row)
            var forms = [literal]
            if let real = realComponents(joinPath(literal)), real != literal { forms.append(real) }
            denied += forms
            if literal != prefs { leftoverDenied += forms }
        }

        // Allowed: base resolved, category part literal. A symlink anywhere inside the
        // category part therefore never matches. A root at or above protected data
        // (e.g. a broken env where tmp == home) is dropped entirely.
        var simple: [[String]] = [], patterns: [[String]] = []
        for row in Self.allowTable {
            let comps = build(row)
            guard comps.count >= 2, !denied.contains(where: { isPrefix(comps, of: $0, caseInsensitive: true) })
            else { continue }
            if comps.contains("*") { patterns.append(comps) } else { simple.append(comps) }
        }
        // The running bundle is protected but doesn't drop roots (a translocated app lives under
        // $TMPDIR); `isDenied` also refuses any target that contains it.
        if appBundle.pathExtension.lowercased() == "app" {
            let b = resolvedComponents(appBundle.standardizedFileURL.path)
            denied.append(b); leftoverDenied.append(b)
        }
        let support = build(Row(.home, "Library/Application Support"))
        var electron: [[String]] = []
        for name in Self.electronCacheNames {
            let n = name.split(separator: "/").map(String.init)
            electron.append(support + ["*"] + n)
            electron.append(support + ["*", "*"] + n)
            electron.append(support + ["*", "*", "*"] + n)   // e.g. Google/Chrome/Default/<name>
        }

        allowedRoots = simple.map(joinPath)
        deniedPrefixes = denied.map(joinPath)
        allowedPatterns = patterns
        electronPatterns = electron
        leftoverParents = Self.leftoverTable.map { (build(Row(.home, $0.path)), $0.plistOnly) }
        self.leftoverDenied = leftoverDenied
        self.deniedComps = denied
        self.allowedComps = simple
        home = bases[.home]!
        root = bases[.root]!
        ownBundleID = env.ownBundleID
    }

    // MARK: - Checks

    /// True only if `url` may be deleted: under an allowed root (strictly), or an exact
    /// rule-P/rule-E shape, and not denied.
    public func check(_ url: URL) -> Bool {
        guard let p = normalized(url) else { return false }
        if isDenied(p, deniedComps) { return false }
        return isAllowed(p)
    }

    /// Roots below which removed-app files (Homebrew zap lists) may be trashed at any depth.
    static let leftoverDeepRoots: [String] = [
        "Library/Logs", "Library/Application Scripts", "Library/Group Containers", "Library/Cookies",
        ".config", ".local/share", ".local/state",
    ]

    /// Leftovers only (`.trash` actions). Allowed: a direct child of a leftover root (`plistOnly`
    /// roots: `.plist` names only); anything deeper below a direct child of a folder leftover root;
    /// anything below `leftoverDeepRoots`; a home `.folder` not in `RemovedApps.protectedDotNames`.
    /// The denylist applies except `~/Library/Preferences`. Never a `com.apple.*` component or
    /// Elements' own data.
    public func checkLeftover(_ url: URL) -> Bool {
        guard let p = normalized(url) else { return false }
        if isDenied(p, leftoverDenied) { return false }
        let leaf = p.last!
        let lower = leaf.lowercased()
        let own = ownBundleID.lowercased()
        func clean(_ below: ArraySlice<String>) -> Bool {
            for c in below {
                let l = c.lowercased()
                if l.contains("com.apple") { return false }   // also group./systemgroup./TEAMID.com.apple*
                if !own.isEmpty, l.hasPrefix(own) { return false }
            }
            return true
        }
        let parent = Array(p.dropLast())
        for entry in leftoverParents where isPrefix(entry.comps, of: parent) {
            let below = p[entry.comps.count...]
            guard clean(below) else { return false }
            if entry.comps.last == "Application Support", below.first?.lowercased() == "elements" { return false }
            if parent == entry.comps {
                return !entry.plistOnly || lower.hasSuffix(".plist")
            }
            return !entry.plistOnly
        }
        for rel in Self.leftoverDeepRoots {
            let r = home + rel.split(separator: "/").map(String.init)
            if p.count > r.count, isPrefix(r, of: p) { return clean(p[r.count...]) }
        }
        if parent == home, leaf.hasPrefix("."), leaf.count > 1,
           !RemovedApps.protectedDotNames.contains(lower) { return clean([leaf]) }
        return false
    }

    // MARK: - Internals

    /// Resolved parent + unresolved leaf, as components. nil for anything suspicious,
    /// including a parent that doesn't exist or can't be resolved.
    private func normalized(_ url: URL) -> [String]? {
        guard url.isFileURL else { return nil }
        let raw = url.path
        guard raw.hasPrefix("/"), !raw.contains("\0") else { return nil }
        let comps = raw.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let leaf = comps.last, !comps.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        // The parent must fully resolve. Any realpath failure (ENOENT, EACCES, ELOOP, ENOTDIR,
        // a dangling link) refuses: never treat an unresolved component as a literal name.
        let parent = "/" + comps.dropLast().joined(separator: "/")
        guard let resolvedParent = realComponents(parent) else { return nil }
        return resolvedParent + [leaf]
    }

    private func isDenied(_ p: [String], _ list: [[String]]) -> Bool {
        // inside a bundle
        for i in 0..<(p.count - 1) where p[i].lowercased().hasSuffix(".app") && p[i + 1].lowercased() == "contents" {
            return true
        }
        // equal to, below, or containing a protected path
        return list.contains { isPrefix($0, of: p, caseInsensitive: true) || isPrefix(p, of: $0, caseInsensitive: true) }
    }

    private func isAllowed(_ p: [String]) -> Bool {
        for r in allowedComps where p.count > r.count && isPrefix(r, of: p) { return true }
        for r in allowedPatterns where p.count > r.count && matches(r, p) { return true }
        for r in electronPatterns where p.count >= r.count && matches(r, p) { return true }
        let leaf = p.last!.lowercased()
        // P1: ~/Downloads/<name>.dmg|.pkg, direct child
        if p.count == home.count + 2, isPrefix(home + ["Downloads"], of: p),
           leaf.hasSuffix(".dmg") || leaf.hasSuffix(".pkg") { return true }
        // P2: /Applications/Install macOS *.app, direct child (the catalog offers only user-owned ones)
        if p.count == root.count + 2, isPrefix(root + ["Applications"], of: p),
           p.last!.hasPrefix("Install macOS "), p.last!.hasSuffix(".app") { return true }
        // P3: ~/Library/iTunes/<*Software Updates>/…/<name>.ipsw
        let itunes = home + ["Library", "iTunes"]
        if p.count >= itunes.count + 2, isPrefix(itunes, of: p),
           p[itunes.count].lowercased().hasSuffix("software updates"), leaf.hasSuffix(".ipsw") { return true }
        return false
    }
}

// MARK: - Path helpers

/// `prefix` is a component-wise prefix of (or equal to) `path`.
private func isPrefix(_ prefix: [String], of path: [String], caseInsensitive: Bool = false) -> Bool {
    guard prefix.count <= path.count else { return false }
    for (a, b) in zip(prefix, path) {
        if caseInsensitive ? a.lowercased() != b.lowercased() : a != b { return false }
    }
    return true
}

/// `pattern` (with `"*"` = any one name) is a component-wise prefix of `path`.
private func matches(_ pattern: [String], _ path: [String]) -> Bool {
    guard pattern.count <= path.count else { return false }
    for (a, b) in zip(pattern, path) where a != "*" && a != b { return false }
    return true
}

private func joinPath(_ comps: [String]) -> String { "/" + comps.joined(separator: "/") }

/// Full `realpath`, or nil if the path doesn't exist.
private func realComponents(_ path: String) -> [String]? {
    guard let r = realpath(path, nil) else { return nil }
    defer { free(r) }
    return String(cString: r).split(separator: "/").map(String.init)
}

/// `realpath` of the nearest existing ancestor, plus the remaining components unchanged.
/// Used for roots only (they may not exist yet); targets require a full `realpath` of the parent.
private func resolvedComponents(_ path: String) -> [String] {
    var head = path.split(separator: "/").map(String.init)
    var tail: [String] = []
    while true {
        if let r = realComponents(joinPath(head)) { return r + tail }
        guard let last = head.popLast() else { return tail }
        tail.insert(last, at: 0)
    }
}
