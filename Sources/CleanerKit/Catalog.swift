import Foundation

/// Everything a scan needs, injected so tests run against a fake home folder.
public struct ScanContext: Sendable {
    public var env: CleanerEnvironment
    public var hasFullDiskAccess: Bool
    public var running: RunningSet
    /// nil disables leftovers (installed apps couldn't be listed reliably).
    public var installedBundleIDs: Set<String>?
    public var runner: CommandRunner
    public var now: Date

    public init(env: CleanerEnvironment, hasFullDiskAccess: Bool, running: RunningSet = RunningSet(),
                installedBundleIDs: Set<String>? = nil, runner: CommandRunner, now: Date = Date()) {
        self.env = env
        self.hasFullDiskAccess = hasFullDiskAccess
        self.running = running
        self.installedBundleIDs = installedBundleIDs
        self.runner = runner
        self.now = now
    }
}

/// Path-based item discovery per category (spec "Categories and exact rules").
/// One item per top-level child of each root; every emitted path passes `PathRules.check`.
/// Developer caches are one named row per cache (see `devCaches`). Tool-based items (brew, docker,
/// simctl, pnpm, go, conda) are not found here.
public enum Catalog {
    public static let fullDiskAccessReason = "Needs Full Disk Access"

    /// Unsized, rules-checked items for `c`.
    public static func items(_ c: CategoryID, _ ctx: ScanContext) -> [CleanItem] {
        items(c, ctx, rules: PathRules(env: ctx.env))
    }

    static func items(_ c: CategoryID, _ ctx: ScanContext, rules: PathRules) -> [CleanItem] {
        var b = Builder(category: c, ctx: ctx, rules: rules)
        switch c {
        case .userCaches: userCaches(&b)
        case .logs: logs(&b)
        case .homebrew, .nodejs, .python, .xcode, .developer: developer(&b)
        case .browsers: browsers(&b)
        case .mail: mail(&b)
        case .installers: installers(&b)
        case .trash: trash(&b)
        case .leftovers: leftovers(&b)
        }
        return b.items
    }

    // MARK: - Claims under ~/Library/Caches

    /// Ordered claim list for a child of `~/Library/Caches`: a developer category, then browsers,
    /// then user caches. nil means nobody may touch it (Apple system caches, Elements' own).
    static func claimant(ofCachesChild name: String, ownBundleID: String, root: URL) -> CategoryID? {
        if let dev = devCategory(for: "Library/Caches/\(name)") { return dev }
        if browserCacheDirs.contains(name.lowercased()) { return .browsers }
        return isUserCacheAllowed(name, ownBundleID: ownBundleID, root: root) ? .userCaches : nil
    }

    static let browserCacheDirs: Set<String> = [
        "com.apple.safari", "google", "bravesoftware", "microsoft edge", "com.microsoft.edgemac", "arc",
        "company.thebrowser.browser", "vivaldi", "com.operasoftware.opera", "firefox", "thorium", "chromium",
    ]
    /// Apple app caches that are safe to rebuild (spec). `com.apple.iWork.*` by prefix.
    static let appleAllowlist: Set<String> = [
        "com.apple.music", "com.apple.podcasts", "com.apple.tv", "com.apple.appstore", "com.apple.helpd",
    ]

    /// Apple folders (lowercased) whose names carry no `com.apple.` prefix, in `~/Library/Caches`,
    /// `~/Library/Application Support` and `/Library/Caches`. Any other `com.apple*` name is skipped too.
    static let appleSystemCacheDirs: Set<String> = [
        "geoservices", "metadata", "passkit", "familycircled", "siritts", "cloudkit", "familycircle",
        "colorsync", "siri", "sharedfilelistd", "storeassetd", "gamekit", "icloudmailagent",
        "duetexpertcenter", "addressbook", "fontregistry", "mobilesoftwareupdate",
        "animoji", "amsdatamigratortool", "desktop pictures", "knowledge", "clouddocs", "fileprovider",
        "callhistorydb", "callhistorytransactions", "facetime", "music", "homeenergyd", "icdd",
    ]

    /// Apple's by name: in `appleSystemCacheDirs` (case-insensitive), or named after something the
    /// OS ships under `root` (a framework, private framework, `/usr/libexec` tool, CoreServices app
    /// or bundled app). The name is tried as is and lowercased.
    static func isAppleName(_ name: String, root: URL) -> Bool {
        if appleSystemCacheDirs.contains(name.lowercased()) { return true }
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return true }
        for n in Set([name, name.lowercased()]) {
            for rel in ["System/Library/Frameworks/\(n).framework", "System/Library/PrivateFrameworks/\(n).framework",
                        "usr/libexec/\(n)", "System/Library/CoreServices/\(n).app", "System/Applications/\(n).app"] {
                var st = stat()
                if lstat((root / rel).path, &st) == 0 { return true }
            }
        }
        return false
    }

    /// Third-party, or an allowlisted Apple cache; never Elements' own.
    private static func isUserCacheAllowed(_ name: String, ownBundleID: String, root: URL) -> Bool {
        let n = name.lowercased()
        let own = ownBundleID.lowercased()
        if !own.isEmpty, n == own || n.hasPrefix(own + ".") { return false }
        if n.hasPrefix("com.apple.") { return appleAllowlist.contains(n) || n.hasPrefix("com.apple.iwork.") }
        if n.hasPrefix("com.apple") { return false }
        return !isAppleName(name, root: root)
    }

    // MARK: - Application Support caches (rule E)

    /// Application Support folders whose cache dirs belong to Browser caches (developer apps such as
    /// VS Code come from `devCategory(for:)`).
    static let browserAppDirs: Set<String> = [
        "google", "bravesoftware", "microsoft edge", "arc", "vivaldi", "com.operasoftware.opera",
        "thorium", "chromium",
    ]

    private static func electronCategory(ofApp name: String, root: URL) -> CategoryID? {
        let n = name.lowercased()
        if browserAppDirs.contains(n) { return .browsers }
        if let dev = devCategory(for: "Library/Application Support/\(name)") { return dev }
        if n.hasPrefix("com.apple") || isAppleName(name, root: root) { return nil }
        return .userCaches
    }

    /// Cache dirs found by name up to two levels below `<App>` (e.g. `Google/Chrome/Default/Cache`).
    /// `logs` only for the VS Code family.
    private static func electronCaches(_ b: inout Builder) {
        let support = b.home / "Library/Application Support"
        for app in entries(support) where electronCategory(ofApp: app, root: b.ctx.env.root) == b.category {
            let names = b.category == .developer
                ? PathRules.electronCacheNames
                : PathRules.electronCacheNames.filter { $0 != "logs" }
            let heads = Set(names.map { String($0.split(separator: "/")[0]).lowercased() })
            func search(_ dir: URL, _ rel: [String]) {
                guard isRealDir(dir) else { return }
                for name in names {
                    let u = dir / name
                    if exists(u) { b.add(u, title: electronTitle(app: app, rel: rel, name: name)) }
                }
                guard rel.count < 2 else { return }
                for child in entries(dir) where !heads.contains(child.lowercased()) {
                    search(dir / child, rel + [child])
                }
            }
            search(support / app, [])
        }
    }

    /// Friendlier names for well-known browser folders ("Google/Chrome" → "Google Chrome").
    static let appDisplayNames: [String: String] = [
        "google/chrome": "Google Chrome", "google/chrome beta": "Google Chrome Beta",
        "google/chrome canary": "Google Chrome Canary", "bravesoftware/brave-browser": "Brave",
        "arc/user data": "Arc",
    ]
    /// Chromium's downloaded components and models (re-fetched when needed).
    static let electronNameTitles: [String: String] = [
        "component_crx_cache": "component downloads", "extensions_crx_cache": "extension downloads",
        "optimization_guide_model_store": "AI model downloads",
    ]

    /// "Google Chrome/Profile 1 — Code Cache", "Google Chrome — component downloads", "Slack — Cache".
    static func electronTitle(app: String, rel: [String], name: String) -> String {
        var parts = [app] + rel
        if parts.count >= 2, let display = appDisplayNames[parts.prefix(2).joined(separator: "/").lowercased()] {
            parts = [display] + parts.dropFirst(2)
        }
        return "\(parts.joined(separator: "/")) — \(electronNameTitles[name] ?? name)"
    }

    // MARK: - Developer classification

    /// Home-relative path prefixes (component-wise, case-insensitive) and their developer category.
    /// The single place that decides which developer category a cache, tool or app folder belongs to.
    static let devCategoryPrefixes: [(path: String, category: CategoryID)] = [
        ("Library/Caches/Homebrew", .homebrew),
        (".npm", .nodejs), ("Library/pnpm", .nodejs), (".local/share/pnpm", .nodejs),
        ("Library/Caches/Yarn", .nodejs), (".bun", .nodejs), ("Library/Caches/node-gyp", .nodejs),
        (".cache/node", .nodejs), (".cache/yarn", .nodejs), (".cache/pnpm", .nodejs),
        ("Library/Caches/pip", .python), (".cache/pip", .python), (".cache/uv", .python),
        ("Library/Caches/pypoetry", .python), (".conda", .python), ("miniconda3", .python),
        ("anaconda3", .python), ("miniforge3", .python),
        ("Library/Developer", .xcode),
        (".cargo", .developer), ("go", .developer), ("Library/Caches/go-build", .developer),
        (".gradle", .developer), (".m2", .developer), (".nuget", .developer), (".android", .developer),
        (".composer", .developer), (".docker", .developer), ("Library/Caches/CocoaPods", .developer),
        ("Library/Caches/org.carthage.CarthageKit", .developer), ("Library/Caches/deno", .developer),
        ("Library/Caches/composer", .developer), ("Library/Caches/JetBrains", .developer),
        ("Library/Application Support/Code", .developer), ("Library/Application Support/Cursor", .developer),
        ("Library/Application Support/Windsurf", .developer),
    ]
    private static let devPrefixComponents: [([String], CategoryID)] = devCategoryPrefixes.map {
        ($0.path.lowercased().split(separator: "/").map(String.init), $0.category)
    }

    /// The developer category of a home-relative path, or nil when it isn't a developer cache.
    /// `~/Library/Caches/com.apple.dt.*` is Xcode's.
    static func devCategory(for rel: String) -> CategoryID? {
        let comps = rel.lowercased().split(separator: "/").map(String.init)
        if comps.count >= 3, comps[0] == "library", comps[1] == "caches", comps[2].hasPrefix("com.apple.dt.") {
            return .xcode
        }
        for (prefix, cat) in devPrefixComponents where comps.count >= prefix.count && Array(comps.prefix(prefix.count)) == prefix {
            return cat
        }
        return nil
    }

    /// A folder whose children are cleaned together as one named row.
    struct DevCache { var rel: String; var title: String; var defaultSelected = true }

    /// Each row's category comes from `devCategory(for: rel)`.
    static let devCaches: [DevCache] = [
        DevCache(rel: "Library/Developer/Xcode/DerivedData", title: "Derived data"),
        DevCache(rel: "Library/Developer/Xcode/iOS DeviceSupport", title: "iOS device support"),
        DevCache(rel: "Library/Developer/Xcode/watchOS DeviceSupport", title: "watchOS device support"),
        DevCache(rel: "Library/Developer/Xcode/tvOS DeviceSupport", title: "tvOS device support"),
        DevCache(rel: "Library/Developer/Xcode/visionOS DeviceSupport", title: "visionOS device support"),
        DevCache(rel: "Library/Developer/Xcode/Products", title: "Xcode built products"),
        DevCache(rel: "Library/Developer/Xcode/Archives", title: "Xcode archives", defaultSelected: false),
        DevCache(rel: "Library/Developer/Xcode/UserData/Previews", title: "SwiftUI previews"),
        DevCache(rel: "Library/Developer/Xcode/DocumentationCache", title: "Xcode documentation cache"),
        DevCache(rel: "Library/Developer/CoreSimulator/Caches", title: "Simulator caches"),
        DevCache(rel: "Library/Developer/XCPGDevices", title: "Playground devices"),
        DevCache(rel: "Library/Developer/XCTestDevices", title: "Test devices"),
        DevCache(rel: ".npm/_cacache", title: "npm cache"),
        DevCache(rel: ".npm/_npx", title: "npx cache"),
        DevCache(rel: ".npm/_logs", title: "npm logs"),
        DevCache(rel: ".bun/install/cache", title: "Bun cache"),
        DevCache(rel: ".cargo/registry/cache", title: "Cargo registry cache"),
        DevCache(rel: ".cargo/registry/src", title: "Cargo registry sources"),
        DevCache(rel: ".cargo/git/checkouts", title: "Cargo git checkouts"),
        DevCache(rel: ".gradle/caches", title: "Gradle cache"),
        // Older Gradle versions, Maven and NuGet packages re-download when needed: unchecked.
        DevCache(rel: ".gradle/wrapper/dists", title: "Older Gradle versions", defaultSelected: false),
        DevCache(rel: ".m2/repository", title: "Maven repository", defaultSelected: false),
        DevCache(rel: ".nuget/packages", title: "NuGet packages", defaultSelected: false),
        DevCache(rel: ".composer/cache", title: "Composer cache"),
        DevCache(rel: ".android/cache", title: "Android build cache"),
    ]

    /// Titles of developer folders in `~/Library/Caches` (lowercased name); others use the name.
    static let devCachesTitles: [String: String] = [
        "homebrew": "Homebrew cache", "yarn": "Yarn cache", "node-gyp": "node-gyp cache", "pip": "pip cache",
        "pypoetry": "Poetry cache", "go-build": "Go build cache", "cocoapods": "CocoaPods cache",
        "org.carthage.carthagekit": "Carthage cache", "deno": "Deno cache", "composer": "Composer cache",
        "com.apple.dt.xcode": "Xcode cache",
    ]
    /// Titles of developer folders in `~/.cache` (lowercased name).
    static let devXDGTitles: [String: String] = [
        "pip": "pip cache (~/.cache)", "uv": "uv cache", "node": "Node.js cache (~/.cache)",
        "yarn": "Yarn cache (~/.cache)", "pnpm": "pnpm cache (~/.cache)",
    ]

    // MARK: - Categories

    private static func userCaches(_ b: inout Builder) {
        let caches = b.home / "Library/Caches"
        for name in entries(caches)
        where claimant(ofCachesChild: name, ownBundleID: b.ctx.env.ownBundleID, root: b.ctx.env.root) == .userCaches {
            if name.lowercased() == "com.apple.appstore" {
                // Only the URL-cache content (spec).
                b.addChildren(of: caches / name) { $0.hasPrefix("Cache.db") || $0 == "fsCachedData" }
            } else {
                b.add(caches / name)
            }
        }
        if b.ctx.hasFullDiskAccess {
            let containers = b.home / "Library/Containers"
            for c in entries(containers) where containerClaimant(c, b.ctx.env.ownBundleID, b.ctx.env.root) == .userCaches {
                b.addChildren(of: containers / c / "Data/Library/Caches")
            }
            let groups = b.home / "Library/Group Containers"
            for g in entries(groups) {
                let n = g.lowercased(), own = b.ctx.env.ownBundleID.lowercased()
                if n.contains("com.apple.") || (!own.isEmpty && n.contains(own)) { continue }
                b.addChildren(of: groups / g / "Library/Caches")
            }
        } else {
            b.addFullDiskAccessPlaceholder()
        }
        tmpItems(&b)
        b.addChildren(of: b.home / "Library/Saved Application State") { $0.hasSuffix(".savedState") }
        electronCaches(&b)
        // ~/.cache: the XDG cache folder command-line tools use (uv, pip, Prisma, Puppeteer, …).
        // Hugging Face holds downloaded models: offered, but unchecked.
        for name in entries(b.home / ".cache") where devCategory(for: ".cache/\(name)") == nil {
            b.add(b.home / ".cache" / name, defaultSelected: !xdgUncheckedCaches.contains(name.lowercased()))
        }
        let adobe = b.home / "Library/Application Support/Adobe/Common"
        b.addChildren(of: adobe / "Media Cache Files")
        b.addChildren(of: adobe / "Media Cache")
    }

    /// `~/.cache` children that are large downloads people keep on purpose (models).
    static let xdgUncheckedCaches: Set<String> = ["huggingface", "torch", "lm-studio", "whisper"]

    /// `$TMPDIR` children untouched for 3 days. Live daemon state is left alone: dot names,
    /// `com.apple*`, names of running processes, sockets and FIFOs. A folder is aged by the newest
    /// entry anywhere inside it; a file is kept while a companion (`x.db` ↔ `x.db-wal`, either
    /// name prefixing the other) is fresh.
    private static func tmpItems(_ b: inout Builder) {
        let tmp = b.ctx.env.tmp
        let cutoff = b.ctx.now.addingTimeInterval(-3 * 86400)
        let running = Set(b.ctx.running.processNames.map { $0.lowercased() })
        let names = entries(tmp)
        for name in names {
            let n = name.lowercased()
            if n.hasPrefix(".") || n.hasPrefix("com.apple") || running.contains(n) { continue }
            let u = tmp / name
            var st = stat()
            guard lstat(u.path, &st) == 0 else { continue }
            switch st.st_mode & S_IFMT {
            case S_IFSOCK, S_IFIFO:
                continue
            case S_IFDIR:
                var budget = tmpWalkBudget
                guard let newest = newestModification(u, budget: &budget), newest < cutoff else { continue }
            default:
                guard mtime(st) < cutoff else { continue }
                let freshCompanion = names.contains { other in
                    other != name && (other.hasPrefix(name) || name.hasPrefix(other))
                        && (modificationDate(tmp / other).map { $0 >= cutoff } ?? true)
                }
                if freshCompanion { continue }
            }
            b.add(u)
        }
    }

    /// Entries looked at per folder (`$TMPDIR`, leftovers) before it counts as too big to age (and is kept).
    static let tmpWalkBudget = 20_000

    /// Newest mtime of `url` and everything below it (lstat; symlinks never followed). nil when a
    /// folder can't be read, the tree is deeper than 64 levels, or `budget` runs out.
    static func newestModification(_ url: URL, budget: inout Int, depth: Int = 0) -> Date? {
        budget -= 1
        guard budget >= 0, depth <= 64 else { return nil }
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        var newest = mtime(st)
        guard st.st_mode & S_IFMT == S_IFDIR else { return newest }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return nil }
        for name in names {
            guard let m = newestModification(url / name, budget: &budget, depth: depth + 1) else { return nil }
            newest = max(newest, m)
        }
        return newest
    }

    /// Who may clean `~/Library/Containers/<name>/Data/Library/Caches`. Apple containers follow the
    /// user-caches allowlist, except `com.apple.appstore` (its cache is filtered by file name above).
    private static func containerClaimant(_ name: String, _ own: String, _ root: URL) -> CategoryID? {
        let n = name.lowercased()
        if n == "com.apple.safari" { return .browsers }
        if n == "com.apple.appstore" { return nil }
        return isUserCacheAllowed(name, ownBundleID: own, root: root) ? .userCaches : nil
    }

    private static func logs(_ b: inout Builder) {
        b.addChildren(of: b.home / "Library/Logs")
        b.addChildren(of: b.home / "Library/Application Support/CrashReporter")
    }

    /// Homebrew, Node.js, Python, Xcode & simulators, Other developer caches: one named row per
    /// cache, each placed by `devCategory(for:)`.
    private static func developer(_ b: inout Builder) {
        let home = b.home
        func group(_ dir: URL, _ title: String, defaultSelected: Bool = true) {
            b.addGroup(entries(dir).map { dir / $0 }, title: title, defaultSelected: defaultSelected)
        }
        for c in devCaches where devCategory(for: c.rel) == b.category {
            group(home / c.rel, c.title, defaultSelected: c.defaultSelected)
        }
        // pnpm not installed: its whole store is orphaned (installed, `pnpm store prune` is offered).
        if b.category == .nodejs, locateTool("pnpm", in: b.ctx.env) == nil {
            group(home / "Library/pnpm/store", "pnpm store")
        }
        let caches = home / "Library/Caches"
        for name in entries(caches)
        where claimant(ofCachesChild: name, ownBundleID: b.ctx.env.ownBundleID, root: b.ctx.env.root) == b.category {
            if name.lowercased() == "jetbrains" {
                // One row per IDE: each has its own owner process.
                for ide in entries(caches / name) { b.add(caches / name / ide, title: "JetBrains — \(ide)") }
            } else {
                // The Homebrew cache too: `brew cleanup` keeps most of it, so it's cleaned as a folder.
                group(caches / name, devCachesTitles[name.lowercased()] ?? name)
            }
        }
        for name in entries(home / ".cache") where devCategory(for: ".cache/\(name)") == b.category {
            b.add(home / ".cache" / name, title: devXDGTitles[name.lowercased()] ?? "\(name) (~/.cache)")
        }
        electronCaches(&b)
    }

    private static func browsers(_ b: inout Builder) {
        let caches = b.home / "Library/Caches"
        for name in entries(caches)
        where claimant(ofCachesChild: name, ownBundleID: b.ctx.env.ownBundleID, root: b.ctx.env.root) == .browsers {
            if name.lowercased() == "firefox" {
                let profiles = caches / name / "Profiles"
                for prof in entries(profiles) where isRealDir(profiles / prof) {
                    let c2 = profiles / prof / "cache2"
                    if exists(c2) { b.add(c2, title: "Firefox — \(prof)") }
                }
            } else {
                b.addChildren(of: caches / name)
            }
        }
        if b.ctx.hasFullDiskAccess {
            b.addChildren(of: b.home / "Library/Containers/com.apple.Safari/Data/Library/Caches")
        } else {
            b.addFullDiskAccessPlaceholder()
        }
        electronCaches(&b)
    }

    private static func mail(_ b: inout Builder) {
        if b.ctx.hasFullDiskAccess {
            b.addChildren(of: b.home / "Library/Containers/com.apple.mail/Data/Library/Mail Downloads")
        } else {
            b.addFullDiskAccessPlaceholder()
        }
        b.addChildren(of: b.home / "Library/Messages/Caches")
    }

    /// `lstat` owner uid; nil when it can't be read.
    static func lstatOwner(_ url: URL) -> uid_t? {
        var st = stat()
        return lstat(url.path, &st) == 0 ? st.st_uid : nil
    }

    private static func installers(_ b: inout Builder) {
        let apps = b.ctx.env.root / "Applications"
        // Only installers the user owns (e.g. copied in by hand); root-owned ones would need a password.
        for name in entries(apps) where name.hasPrefix("Install macOS ") && name.hasSuffix(".app") {
            guard lstatOwner(apps / name) == b.ctx.env.uid else { continue }
            b.add(apps / name, defaultSelected: false)
        }
        let cutoff = b.ctx.now.addingTimeInterval(-30 * 86400)
        let downloads = b.home / "Downloads"
        for name in entries(downloads) {
            let n = name.lowercased()
            guard n.hasSuffix(".dmg") || n.hasSuffix(".pkg"),
                  let m = modificationDate(downloads / name), m < cutoff else { continue }
            b.add(downloads / name, defaultSelected: false)
        }
        let itunes = b.home / "Library/iTunes"
        for dir in entries(itunes) where dir.lowercased().hasSuffix("software updates") {
            b.addChildren(of: itunes / dir) { $0.lowercased().hasSuffix(".ipsw") }
        }
    }

    public static let leftoversUnavailableReason = "Can't list installed apps reliably"

    /// Reverse-DNS entries no installed or running app, and no live launchd job, relates to.
    /// Containers only with Full Disk Access; LaunchAgents only when their program is gone.
    /// Kept as well: anything touched in the last 30 days (newest entry anywhere inside), and
    /// entries whose vendor (`com.<vendor>.…`) names a command-line tool on the search paths,
    /// e.g. `com.vercel.cli` while `vercel` is installed (CLI tools aren't apps; their login lives there).
    /// `~/Library/Caches` is left out: User caches already offers (and deletes) those entries.
    private static func leftovers(_ b: inout Builder) {
        guard let installed = b.ctx.installedBundleIDs else {
            b.addPlaceholder(key: "unavailable", reason: leftoversUnavailableReason, action: .trash)
            return
        }
        var keep = installed.union(b.ctx.running.bundleIDs)
        let userAgents = b.home / "Library/LaunchAgents"
        var deadAgents: Set<String> = []
        let root = b.ctx.env.root
        for dir in [userAgents, root / "Library/LaunchAgents", root / "Library/LaunchDaemons"] {
            for name in entries(dir) where name.lowercased().hasSuffix(".plist") {
                let agent = LaunchAgentInfo(contentsOf: dir / name)
                if agent.programGone {
                    if dir == userAgents { deadAgents.insert(name) }
                } else {
                    if let label = agent.label { keep.insert(label) }
                    if let id = normalizeBundleName(name) { keep.insert(id) }
                }
            }
        }
        let matcher = LeftoverMatcher(installed: keep)
        let tools = toolNames(b.ctx.env)
        let cutoff = b.ctx.now.addingTimeInterval(-30 * 86400)
        for (rel, _) in PathRules.leftoverTable {
            if rel == "Library/Caches" { continue }
            if rel == "Library/Containers" && !b.ctx.hasFullDiskAccess { continue }
            let dir = b.home / rel
            for name in entries(dir) where matcher.isLeftover(name) {
                if dir == userAgents && !deadAgents.contains(name) { continue }
                if let id = normalizeBundleName(name) {
                    let vendor = id.split(separator: ".")[1].lowercased()
                    if tools.contains(vendor) { continue }
                }
                var budget = tmpWalkBudget
                guard let newest = newestModification(dir / name, budget: &budget), newest < cutoff else { continue }
                b.addLeftover(dir / name, title: "\(name) — \(dir.lastPathComponent)")
            }
        }
    }

    /// Lowercased names of the executables in `env.toolSearchPaths`.
    static func toolNames(_ env: CleanerEnvironment) -> Set<String> {
        var names: Set<String> = []
        let fm = FileManager.default
        for dir in env.toolSearchPaths {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
                let path = (dir as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue, fm.isExecutableFile(atPath: path) {
                    names.insert(name.lowercased())
                }
            }
        }
        return names
    }

    private static func trash(_ b: inout Builder) {
        b.addChildren(of: b.home / ".Trash")
        let volumes = b.ctx.env.volumes
        let uid = String(b.ctx.env.uid)
        for name in entries(volumes) {
            let vol = volumes / name
            // Symlinked entries (e.g. the boot volume's alias) are skipped; so are read-only
            // and network volumes.
            guard isRealDir(vol), FileManager.default.isWritableFile(atPath: vol.path) else { continue }
            if let local = try? vol.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal, !local { continue }
            b.addChildren(of: vol / ".Trashes" / uid)
        }
    }
}

// MARK: - Builder

/// Collects one category's items; drops anything `PathRules` refuses and duplicate ids.
private struct Builder {
    let category: CategoryID
    let ctx: ScanContext
    let rules: PathRules
    var items: [CleanItem] = []
    private var seen: Set<String> = []

    init(category: CategoryID, ctx: ScanContext, rules: PathRules) {
        self.category = category; self.ctx = ctx; self.rules = rules
    }

    var home: URL { ctx.env.home }

    mutating func add(_ url: URL, title: String? = nil, defaultSelected: Bool = true) {
        guard rules.check(url) else { return }
        let item = CleanItem(category: category, title: title ?? url.lastPathComponent, paths: [url],
                             action: .deleteContents, defaultSelected: defaultSelected)
        guard seen.insert(item.id).inserted else { return }
        items.append(item)
    }

    /// One item covering several paths (each must pass the rules; failing ones are dropped).
    mutating func addGroup(_ urls: [URL], title: String, defaultSelected: Bool = true) {
        let ok = urls.filter { rules.check($0) }
        guard !ok.isEmpty else { return }
        let item = CleanItem(category: category, title: title, paths: ok, action: .deleteContents,
                             defaultSelected: defaultSelected)
        guard seen.insert(item.id).inserted else { return }
        items.append(item)
    }

    /// One item per child of `root`. A missing, unreadable or symlinked root yields nothing.
    mutating func addChildren(of root: URL, defaultSelected: Bool = true,
                              where keep: (String) -> Bool = { _ in true }) {
        for name in entries(root) where keep(name) {
            add(root / name, defaultSelected: defaultSelected)
        }
    }

    /// A `.trash` item (leftovers only), unchecked by default; must pass `PathRules.checkLeftover`.
    mutating func addLeftover(_ url: URL, title: String) {
        guard rules.checkLeftover(url) else { return }
        let item = CleanItem(category: category, title: title, paths: [url], action: .trash, defaultSelected: false)
        guard seen.insert(item.id).inserted else { return }
        items.append(item)
    }

    mutating func addFullDiskAccessPlaceholder() {
        addPlaceholder(key: "fda", reason: Catalog.fullDiskAccessReason)
    }

    /// A path-less, disabled row that explains why the category shows nothing.
    mutating func addPlaceholder(key: String, reason: String, action: CleanAction = .deleteContents) {
        items.append(CleanItem(id: "\(category.rawValue):\(key)", category: category, title: reason, paths: [],
                               action: action, defaultSelected: false, disabledReason: reason))
    }
}

// MARK: - Filesystem helpers (lstat-based; never follow a symlinked root)

func / (lhs: URL, rhs: String) -> URL { lhs.appending(path: rhs) }

private func exists(_ url: URL) -> Bool {
    var st = stat()
    return lstat(url.path, &st) == 0
}

private func isRealDir(_ url: URL) -> Bool {
    var st = stat()
    return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
}

/// Sorted child names of a real (non-symlink) directory; [] if missing or unreadable.
func entries(_ dir: URL) -> [String] {
    guard isRealDir(dir) else { return [] }
    return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
}

private func modificationDate(_ url: URL) -> Date? {
    var st = stat()
    guard lstat(url.path, &st) == 0 else { return nil }
    return mtime(st)
}

private func mtime(_ st: stat) -> Date {
    let t = st.st_mtimespec
    return Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_nsec) / 1e9)
}
