import Foundation

// MARK: - Homebrew's cask index

/// One Homebrew cask, reduced to what leftover matching needs.
public struct CaskRecord: Sendable, Equatable {
    public var token: String
    /// Display names ("Zed", "Grok Build", "Cursor").
    public var names: [String]
    /// `.app` file names it installs ("Zed.app").
    public var apps: [String]
    /// Command names it links ("zed").
    public var binaries: [String]
    /// Bundle ids it names in `uninstall` (quit, signal, launchctl, login item).
    public var bundleIDs: [String]
    /// `zap` trash/delete patterns, as written (`~/Library/Application Support/Zed`, globs allowed).
    public var zap: [String]
    /// Installs through a package, installer or suite: the app can live anywhere, so it's never
    /// judged removed (its zap paths still protect shared folders).
    public var packageInstall: Bool
    /// Its uninstall only quits the app (or removes its login item): `brew uninstall` needs no admin.
    public var simpleUninstall: Bool

    public init(token: String, names: [String] = [], apps: [String] = [], binaries: [String] = [],
                bundleIDs: [String] = [], zap: [String] = [], packageInstall: Bool = false,
                simpleUninstall: Bool = true) {
        self.token = token; self.names = names; self.apps = apps; self.binaries = binaries
        self.bundleIDs = bundleIDs; self.zap = zap; self.packageInstall = packageInstall
        self.simpleUninstall = simpleUninstall
    }
}

/// Reads the cask list Homebrew keeps on disk (`~/Library/Caches/Homebrew/api`). Nothing is
/// downloaded; without Homebrew (or before its first update) there is simply no list.
public enum CaskIndex {
    /// The newest readable index under `home`: the combined `internal/packages.*.jws.json.payload`
    /// (Homebrew 5+), else the older `cask.jws.json`.
    public static func load(home: URL) -> [CaskRecord]? {
        let api = home / "Library/Caches/Homebrew/api"
        let internalDir = api / "internal"
        let combined = entries(internalDir).filter { $0.hasPrefix("packages.") && $0.hasSuffix(".jws.json.payload") }
        for name in combined {
            if let data = FileManager.default.contents(atPath: (internalDir / name).path),
               let records = parse(data), !records.isEmpty { return records }
        }
        if let data = FileManager.default.contents(atPath: (api / "cask.jws.json").path),
           let records = parse(data), !records.isEmpty { return records }
        return nil
    }

    /// Parses either format: the combined index (one JSON document per line, the one with
    /// `"casks": {token: {names, raw_artifacts}}`), or `cask.jws.json` (`{"payload": "<json array>"}`).
    public static func parse(_ data: Data) -> [CaskRecord]? {
        // Combined index: find the line that holds the casks.
        var start = data.startIndex
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: UInt8(ascii: "\n")) ?? data.endIndex
            let line = data[start..<end]
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                if let casks = obj["casks"] as? [String: Any] {
                    return casks.compactMap { token, v in (v as? [String: Any]).map { record(token, $0) } }
                        .sorted { $0.token < $1.token }
                }
                if let payload = obj["payload"] as? String, let p = payload.data(using: .utf8),
                   let list = try? JSONSerialization.jsonObject(with: p) as? [[String: Any]] {
                    return list.compactMap { c in (c["token"] as? String).map { record($0, c) } }
                        .sorted { $0.token < $1.token }
                }
            }
            start = end < data.endIndex ? data.index(after: end) : end
        }
        return nil
    }

    /// One cask from either format. Artifacts are `[":app", args…]` lists (combined index) or
    /// `{"app": [args…]}` dicts (older index); keys lose their leading colon.
    static func record(_ token: String, _ c: [String: Any]) -> CaskRecord {
        var r = CaskRecord(token: token)
        r.names = (c["names"] as? [String]) ?? (c["name"] as? [String]) ?? []
        var artifacts: [(String, [Any])] = []
        for a in (c["raw_artifacts"] as? [[Any]]) ?? [] {
            guard let key = a.first as? String else { continue }
            var args: [Any] = []
            for v in a.dropFirst() {
                if let list = v as? [Any] { args += list } else { args.append(v) }
            }
            artifacts.append((key, args))
        }
        for a in (c["artifacts"] as? [[String: Any]]) ?? [] {
            for (key, v) in a { artifacts.append((key, (v as? [Any]) ?? [v])) }
        }
        func strings(_ v: Any?) -> [String] {
            if let s = v as? String { return [s] }
            return (v as? [Any])?.compactMap { $0 as? String } ?? []
        }
        func base(_ s: String) -> String { (s as NSString).lastPathComponent }
        let simpleKeys: Set<String> = ["quit", "signal", "login_item"]
        for (rawKey, args) in artifacts {
            let key = rawKey.hasPrefix(":") ? String(rawKey.dropFirst()) : rawKey
            let dicts = args.compactMap { $0 as? [String: Any] }.map { d in
                Dictionary(uniqueKeysWithValues: d.map { ($0.key.hasPrefix(":") ? String($0.key.dropFirst()) : $0.key, $0.value) })
            }
            switch key {
            case "app":
                r.apps += args.compactMap { $0 as? String }.map(base)
                r.apps += dicts.flatMap { strings($0["target"]) }.map(base)
            case "binary":
                if let target = dicts.compactMap({ $0["target"] as? String }).first {
                    r.binaries.append(base(target))
                } else if let first = args.first as? String {
                    r.binaries.append(base(first))
                }
            case "zap":
                for d in dicts { r.zap += strings(d["trash"]) + strings(d["delete"]) }
            case "uninstall":
                for d in dicts {
                    r.bundleIDs += strings(d["quit"]) + strings(d["launchctl"])
                    // signal: [["TERM", "com.x.app"], …] or ["TERM", "com.x.app"]
                    if let sig = d["signal"] as? [Any] {
                        let pairs = sig.compactMap { $0 as? [Any] }
                        for p in pairs.isEmpty ? [sig] : pairs { if let id = p.last as? String { r.bundleIDs.append(id) } }
                    }
                    if !Set(d.keys).isSubset(of: simpleKeys) { r.simpleUninstall = false }
                }
            case "pkg", "installer", "suite":
                r.packageInstall = true
                r.simpleUninstall = false
            case "preflight_steps", "postflight_steps", "uninstall_preflight_steps", "uninstall_postflight_steps",
                 "prefpane", "qlplugin", "service", "input_method", "keyboard_layout", "screen_saver",
                 "audio_unit_plugin", "vst_plugin", "vst3_plugin", "colorpicker", "dictionary", "artifact":
                r.simpleUninstall = false
            default:
                break
            }
        }
        r.bundleIDs = r.bundleIDs.filter { normalizeBundleName($0, minComponents: 2) != nil }
        return r
    }
}

// MARK: - Installed-app knowledge

/// What's installed, for leftover matching: bundle ids, `.app` names and name words.
public struct AppInventory: Sendable, Equatable {
    public var ids: Set<String>
    /// Lowercased `.app` file names ("zed.app").
    public var appNames: Set<String>
    /// Lowercased words of app names, bundle names, executables and ids (see `nameTokens(_:)`).
    public var tokens: Set<String>

    public init(ids: Set<String> = [], appNames: Set<String> = [], tokens: Set<String> = []) {
        self.ids = ids; self.appNames = appNames; self.tokens = tokens
    }
}

/// Lowercased words of at least 3 characters: split at case changes and non-alphanumerics,
/// trailing digits dropped ("Stacher7" → "stacher", "ClipGrab" → "clip", "grab").
public func nameTokens(_ s: String) -> Set<String> {
    var words: [String] = []
    var cur = ""
    var prevLower = false
    for ch in s {
        guard ch.isASCII, ch.isLetter || ch.isNumber else {
            if !cur.isEmpty { words.append(cur); cur = "" }
            prevLower = false
            continue
        }
        if ch.isUppercase && prevLower && !cur.isEmpty { words.append(cur); cur = "" }
        cur.append(ch)
        prevLower = ch.isLowercase || ch.isNumber
    }
    if !cur.isEmpty { words.append(cur) }
    var out: Set<String> = []
    for w in words {
        var t = w.lowercased()
        while let last = t.last, last.isNumber { t.removeLast() }
        if t.count >= 3 { out.insert(t) }
    }
    return out
}

// MARK: - Removed apps

/// A removed app found through Homebrew's zap list: its leftover paths, and its Homebrew record
/// when Homebrew still lists it as installed (the app was deleted by hand).
public struct RemovedApp: Sendable, Equatable {
    public var token: String
    public var title: String
    public var paths: [URL]
    /// `brew uninstall --cask --force <token>` clears the stale record without admin rights.
    public var staleRecord: Bool
}

public enum RemovedApps {
    /// Home folders (lowercased names) never offered even when a zap list names them: shared
    /// tool state, credentials and shell files.
    static let protectedDotNames: Set<String> = [
        ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".config", ".local", ".cache", ".trash",
        ".npm", ".npmrc", ".yarn", ".yarnrc", ".pnpm-store", ".cargo", ".rustup", ".gradle", ".m2", ".android",
        ".swiftpm", ".gitconfig", ".git", ".gk", ".zshrc", ".zshenv", ".zprofile", ".zsh_history", ".zsh_sessions",
        ".bashrc", ".bash_profile", ".bash_history", ".bash_sessions", ".profile", ".cfusertextencoding",
        ".ds_store", ".netrc", ".gem", ".rbenv", ".pyenv", ".nvm", ".bun", ".deno", ".vscode", ".ollama",
        ".claude", ".codex", ".viminfo", ".vim", ".oh-my-zsh", ".password-store", ".terraform.d", ".pub-cache",
        ".sdkman", ".jenv", ".nix-profile", ".nix-defexpr", ".conda", ".condarc", ".ipython", ".jupyter",
        ".keras", ".huggingface", ".cocoapods", ".fastlane", ".expo", ".dotnet", ".nuget", ".asdf", ".mix",
        ".hex", ".stack", ".ghcup", ".opam", ".julia", ".lesshst", ".python_history", ".node_repl_history",
    ]

    /// Removed apps with leftovers on this Mac.
    ///
    /// A cask counts as removed when it installs an app (not through a package), none of its apps
    /// is installed, none of its commands is on the search paths, none of its bundle ids is
    /// installed or running, and at least one of its zap paths in `~/Library` is clearly its own
    /// (named after its bundle id or the app). Each zap path must then pass `rules.checkLeftover`,
    /// must not overlap a zap path of a cask that is still installed (shared folders), must not be
    /// owned by an installed app, and in the home folder (`~/.x`, `~/.config`, `~/.local`) must be
    /// untouched for 3 days. A path is offered once, under the cask that names the most of them.
    public static func find(records: [CaskRecord], inventory: AppInventory, keepIDs: Set<String>,
                            tools: Set<String>, caskroom: Set<String>, ctx: ScanContext,
                            rules: PathRules) -> [RemovedApp] {
        let home = ctx.env.home.standardizedFileURL.path
        let keep = keepIDs.union(inventory.ids).union(ctx.running.bundleIDs)
        let products = Set(keep.map { productKey($0) })
        let running = Set(ctx.running.processNames.map { $0.lowercased() })
        func related(_ id: String) -> Bool {
            let l = id.lowercased()
            return l.hasPrefix("com.apple.") || keep.contains { $0.lowercased() == l } || products.contains(productKey(l))
        }
        func installed(_ r: CaskRecord) -> Bool {
            if r.apps.contains(where: { inventory.appNames.contains($0.lowercased()) }) { return true }
            if r.apps.contains(where: { running.contains(($0 as NSString).deletingPathExtension.lowercased()) }) { return true }
            if r.binaries.contains(where: { tools.contains($0.lowercased()) }) { return true }
            return r.bundleIDs.contains(where: related)
        }

        let library = home + "/Library/"
        func existing(_ r: CaskRecord) -> [String] {
            Array(Set(r.zap.compactMap { expandTilde($0, home: home) }.flatMap(globPaths))).sorted()
        }
        /// A ~/Library entry named after the cask's bundle id or app: it really lived here.
        func hasEvidence(_ r: CaskRecord, _ paths: [String]) -> Bool {
            let names = Set((r.names + r.apps.map { ($0 as NSString).deletingPathExtension })
                .map { $0.lowercased().filter { $0.isLetter || $0.isNumber } })
            return paths.contains { p in
                guard p.hasPrefix(library), !p.lowercased().contains("com.apple") else { return false }
                let leaf = (p as NSString).lastPathComponent
                if normalizeBundleName(leaf, minComponents: 2) != nil { return true }
                return names.contains(leaf.lowercased().filter { $0.isLetter || $0.isNumber })
            }
        }

        // Installed casks, and package or app-less casks that have lived here (their install can't be
        // checked), protect every path their zap lists name or sit inside.
        var protected: [String] = []
        var candidates: [(record: CaskRecord, paths: [String])] = []
        for r in records where !r.zap.isEmpty {
            let undecidable = r.packageInstall || r.apps.isEmpty
            if !undecidable && !installed(r) {
                let paths = existing(r)
                if !paths.isEmpty, hasEvidence(r, paths) { candidates.append((r, paths)) }
                continue
            }
            if !undecidable || hasEvidence(r, existing(r)) {
                protected += r.zap.compactMap { expandTilde($0, home: home) }
            }
        }
        func overlapsProtected(_ path: String) -> Bool {
            for p in protected {
                if hasGlob(p) {
                    if fnmatch(p, path, FNM_PATHNAME) == 0 { return true }
                    let lit = literalPrefix(p)
                    if lit.count > path.count, isUnder(lit, path) { return true }
                } else if p == path || isUnder(path, p) || isUnder(p, path) {
                    return true
                }
            }
            return false
        }

        let cutoff = ctx.now.addingTimeInterval(-3 * 86400)
        var found: [(record: CaskRecord, paths: [String])] = []
        for (r, paths) in candidates {
            var kept: [String] = []
            for p in paths {
                let url = URL(fileURLWithPath: p)
                guard rules.checkLeftover(url), !overlapsProtected(p) else { continue }
                switch Ownership.owner(forPath: url, env: ctx.env) {
                case .bundleID(let id) where related(id): continue
                case .process: continue
                default: break
                }
                if !p.hasPrefix(library) {
                    var budget = Catalog.leftoverWalkBudget
                    guard let newest = Catalog.newestFileModification(url, budget: &budget), newest < cutoff else { continue }
                }
                kept.append(p)
            }
            if !kept.isEmpty { found.append((r, kept)) }
        }

        // One owner per path: the cask that names the most paths, then the plain token.
        found.sort { a, b in
            if a.paths.count != b.paths.count { return a.paths.count > b.paths.count }
            let aa = a.record.token.contains("@"), ba = b.record.token.contains("@")
            if aa != ba { return !aa }
            return a.record.token < b.record.token
        }
        var taken: [String] = []
        var result: [RemovedApp] = []
        for f in found {
            let mine = f.paths.filter { p in !taken.contains { $0 == p || isUnder(p, $0) || isUnder($0, p) } }
            // Drop paths nested inside another of this app's paths.
            let top = mine.filter { p in !mine.contains { $0 != p && isUnder(p, $0) } }
            guard !top.isEmpty else { continue }
            taken += top
            result.append(RemovedApp(token: f.record.token, title: title(f.record, top),
                                     paths: top.map { URL(fileURLWithPath: $0) },
                                     staleRecord: caskroom.contains(f.record.token) && f.record.simpleUninstall))
        }
        // Homebrew still lists an app whose files are all gone: only the record is left.
        for r in records where caskroom.contains(r.token) && r.simpleUninstall && !r.packageInstall
        && !r.apps.isEmpty && !installed(r) && !result.contains(where: { $0.token == r.token }) {
            result.append(RemovedApp(token: r.token, title: title(r, []), paths: [], staleRecord: true))
        }
        return result.sorted { $0.title.lowercased() < $1.title.lowercased() }
    }

    /// The display name that matches one of its folders, else the first name, else the token.
    static func title(_ r: CaskRecord, _ paths: [String]) -> String {
        let leaves = Set(paths.map { ($0 as NSString).lastPathComponent.lowercased() })
        return r.names.first { leaves.contains($0.lowercased()) } ?? r.names.first ?? r.token
    }

    static func productKey(_ id: String) -> String {
        id.lowercased().split(separator: ".").prefix(3).joined(separator: ".")
    }

    static func expandTilde(_ pattern: String, home: String) -> String? {
        guard pattern.hasPrefix("~/"), !pattern.contains("/../"), !pattern.hasSuffix("/..") else { return nil }
        return home + pattern.dropFirst(1)
    }

    static func hasGlob(_ p: String) -> Bool { p.contains { "*?[{".contains($0) } }

    /// The directory part before the first wildcard component.
    static func literalPrefix(_ p: String) -> String {
        var out: [Substring] = []
        for c in p.split(separator: "/") {
            if c.contains(where: { "*?[{".contains($0) }) { break }
            out.append(c)
        }
        return "/" + out.joined(separator: "/")
    }

    /// Existing matches (lstat; links are not followed). Brace patterns are expanded by glob(3).
    static func globPaths(_ pattern: String) -> [String] {
        guard hasGlob(pattern) else {
            var st = stat()
            return lstat(pattern, &st) == 0 ? [pattern] : []
        }
        var g = glob_t()
        defer { globfree(&g) }
        guard glob(pattern, GLOB_BRACE | GLOB_NOSORT, nil, &g) == 0 else { return [] }
        var out: [String] = []
        for i in 0..<Int(g.gl_pathc) {
            if let c = g.gl_pathv[i] { out.append(String(cString: c)) }
        }
        return out
    }

    static func isUnder(_ path: String, _ root: String) -> Bool { path.hasPrefix(root + "/") }
}
