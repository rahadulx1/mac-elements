import AppKit
import Darwin

/// Bundle ids and process names that are running right now.
public struct RunningSet: Sendable {
    public var bundleIDs: Set<String>
    public var processNames: Set<String>

    public init(bundleIDs: Set<String> = [], processNames: Set<String> = []) {
        self.bundleIDs = bundleIDs
        self.processNames = processNames
    }

    /// Bundle ids compare case-insensitively and match helpers both ways: equal, or one a prefix
    /// of the other at a "." boundary (`com.foo.app` ↔ `com.foo.app.helper`). Process names exactly.
    /// No owner is never running.
    public func isRunning(_ owner: Owner?) -> Bool {
        switch owner {
        case .bundleID(let id)?:
            let lower = id.lowercased()
            return bundleIDs.contains { running in
                let r = running.lowercased()
                return r == lower || r.hasPrefix(lower + ".") || lower.hasPrefix(r + ".")
            }
        case .process(let name)?:
            return processNames.contains(name)
        case nil:
            return false
        }
    }
}

extension RunningSet {
    /// What runs right now: GUI apps' bundle ids (`NSWorkspace`) and every process name
    /// (`proc_listallpids` + `proc_name`, for CLI tools and daemons).
    public static func live() -> RunningSet {
        let ids = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        var names: Set<String> = []
        let count = proc_listallpids(nil, 0)
        if count > 0 {
            var pids = [pid_t](repeating: 0, count: Int(count) + 64)
            let n = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
            var buf = [CChar](repeating: 0, count: 256)
            for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
                if proc_name(pid, &buf, UInt32(buf.count)) > 0 {
                    names.insert(String(cString: buf))
                }
            }
        }
        return RunningSet(bundleIDs: Set(ids), processNames: names)
    }
}

/// Who owns a cleanable path, for the "is its app open" check.
public enum Ownership {
    /// Folder paths (relative to a category root, compared case-insensitively) that carry no
    /// bundle id in their name.
    public static let ownerMap: [String: Owner] = [
        "Google/Chrome": .bundleID("com.google.Chrome"),
        "Firefox": .bundleID("org.mozilla.firefox"),
        "Code": .bundleID("com.microsoft.VSCode"),
        "Slack": .bundleID("com.tinyspeck.slackmacgap"),
        "Adobe": .bundleID("com.adobe"),                 // any running Adobe app (prefix match)
        "Homebrew": .process("brew"),
        ".npm": .process("node"),
        "Yarn": .process("node"),
        "node-gyp": .process("node"),
        ".bun": .process("bun"),
        "Library/pnpm": .process("pnpm"),
        ".cargo": .process("cargo"),
        ".gradle": .process("java"),
        "Arc": .bundleID("company.thebrowser.Browser"),
        "BraveSoftware": .bundleID("com.brave.Browser"),
        "Microsoft Edge": .bundleID("com.microsoft.edgemac"),
        "Vivaldi": .bundleID("com.vivaldi.Vivaldi"),
        "com.operasoftware.Opera": .bundleID("com.operasoftware.Opera"),
        "Thorium": .bundleID("org.chromium.Thorium"),
        "Chromium": .bundleID("org.chromium.Chromium"),
        "discord": .bundleID("com.hnc.Discord"),
        "Spotify": .bundleID("com.spotify.client"),
        "Microsoft/Teams": .bundleID("com.microsoft.teams2"),
        "Notion": .bundleID("notion.id"),
        "Figma": .bundleID("com.figma.Desktop"),
        "Cursor": .bundleID("com.todesktop.230313mzl4w4u92"),
        "Windsurf": .bundleID("com.exafunction.windsurf"),
    ]

    /// `JetBrains/<Product><version>` → the IDE's process name.
    static let jetBrainsProcesses: [String: String] = [
        "intellijidea": "idea", "ideaic": "idea", "pycharm": "pycharm", "pycharmce": "pycharm",
        "webstorm": "webstorm", "goland": "goland", "clion": "clion", "phpstorm": "phpstorm",
        "rubymine": "rubymine", "rider": "rider", "datagrip": "datagrip", "rustrover": "rustrover",
        "fleet": "Fleet",
    ]

    /// Lowercased map keys, split into components.
    private static let lowerMap: [String: Owner] =
        Dictionary(uniqueKeysWithValues: ownerMap.map { ($0.key.lowercased(), $0.value) })
    private static let maxKeyDepth = ownerMap.keys.map { $0.split(separator: "/").count }.max() ?? 1

    /// Containers/<id> and Group Containers/<team.id> → that id; anything below `~/Library/Developer`
    /// → Xcode; a reverse-DNS first component (2+ components) under a category root → that id; otherwise the longest `ownerMap` key that prefixes the path below
    /// the category root. nil when nothing identifies an owner.
    public static func owner(forPath url: URL, env: CleanerEnvironment) -> Owner? {
        let target = components(url)
        for home in bases(env.home) {
            guard let rel = below(home, target) else { continue }
            if rel.count >= 3, rel[0] == "Library", rel[1] == "Containers" { return .bundleID(rel[2]) }
            if rel.count >= 3, rel[0] == "Library", rel[1] == "Developer" { return .bundleID(xcodeBundleID) }
            if rel.count >= 2, rel[0] == ".cache" { return .process(rel[1]) }   // ~/.cache/<tool>
            if rel.count >= 3, rel[0] == "Library", rel[1] == "Group Containers" {
                let id = stripContainerPrefix(rel[2])
                return id.contains(".") ? .bundleID(id) : nil
            }
            for root in homeRoots {
                if let sub = below(root, rel) { return owner(belowRoot: sub) }
            }
            return lookup(rel)   // ~/.npm, ~/.cargo, ~/.gradle …
        }
        let roots = bases(env.root).flatMap { [$0 + ["Library", "Caches"], $0 + ["Library", "Logs"]] }
            + bases(env.tmp)
        for root in roots {
            if let sub = below(root, target) { return owner(belowRoot: sub) }
        }
        return nil
    }

    /// Owner of everything under `~/Library/Developer` (DerivedData, CoreSimulator, Xcode/*).
    static let xcodeBundleID = "com.apple.dt.Xcode"

    /// Category roots under the home folder whose first child is named after its owner.
    private static let homeRoots: [[String]] = [
        "Caches", "Application Support", "Saved Application State", "HTTPStorages", "WebKit",
        "Preferences", "LaunchAgents", "Logs",
    ].map { ["Library", $0] }

    private static func owner(belowRoot sub: [String]) -> Owner? {
        guard let first = sub.first else { return nil }
        if let id = normalizeBundleName(first, minComponents: 2) { return .bundleID(id) }
        if first.lowercased() == "jetbrains", sub.count >= 2 {
            let product = String(sub[1].prefix { !$0.isNumber }).lowercased()
            if let name = jetBrainsProcesses[product] { return .process(name) }
        }
        return lookup(sub)
    }

    private static func lookup(_ rel: [String]) -> Owner? {
        for n in stride(from: min(rel.count, maxKeyDepth), through: 1, by: -1) {
            if let o = lowerMap[rel.prefix(n).joined(separator: "/").lowercased()] { return o }
        }
        return nil
    }

    private static func components(_ url: URL) -> [String] {
        url.standardizedFileURL.path.split(separator: "/").map(String.init)
    }

    /// A base folder as given and, if different, as resolved (temp dirs live behind /var).
    private static func bases(_ url: URL) -> [[String]] {
        let literal = components(url)
        guard let r = realpath(url.path, nil) else { return [literal] }
        defer { free(r) }
        let real = String(cString: r).split(separator: "/").map(String.init)
        return real == literal ? [literal] : [literal, real]
    }

    /// Components of `path` strictly below `base`, or nil.
    private static func below(_ base: [String], _ path: [String]) -> [String]? {
        guard path.count > base.count, Array(path.prefix(base.count)) == base else { return nil }
        return Array(path.dropFirst(base.count))
    }
}
