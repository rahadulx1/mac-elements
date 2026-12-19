import Foundation

/// Junk that is cleaned through the tools' own commands (brew, docker, simctl, pnpm, go,
/// tmutil, softwareupdate). Tools are located via `env.toolSearchPaths` and run through
/// `ctx.runner`; a missing tool or failing command yields no item. Never throws.
public enum ToolItems {
    public static func items(_ c: CategoryID, _ ctx: ScanContext) -> [CleanItem] {
        switch c {
        case .developer:
            return brew(ctx) + docker(ctx) + simulators(ctx) + runtimes(ctx) + pnpm(ctx) + go(ctx) + conda(ctx)
        case .snapshots: return snapshots(ctx)
        case .installers: return updates(ctx)
        default: return []
        }
    }

    // MARK: - Developer

    private static func brew(_ ctx: ScanContext) -> [CleanItem] {
        guard let tool = locateTool("brew", in: ctx.env) else { return [] }
        let r = ctx.runner.run(tool, ["cleanup", "--prune=all", "-s", "-n"])
        guard r.status == 0 else { return [] }
        // The cache folder is its own "Homebrew cache" row; count only what lies outside it
        // (old installed versions).
        let cache = ctx.env.home.appending(path: "Library/Caches/Homebrew").standardizedFileURL.path + "/"
        var size: UInt64 = 0
        for line in r.stdout.split(whereSeparator: \.isNewline) {
            let prefix = "Would remove: "
            guard line.hasPrefix(prefix) else { continue }
            var path = String(line.dropFirst(prefix.count))
            if let r = path.range(of: " (") { path = String(path[..<r.lowerBound]) }
            guard path.hasPrefix("/") else { continue }
            let url = URL(fileURLWithPath: path)
            guard !(url.standardizedFileURL.path + "/").hasPrefix(cache) else { continue }
            size &+= allocatedSize(of: url)
        }
        guard size > 0 else { return [] }
        return [CleanItem(category: .developer, title: "Homebrew: old versions",
                          action: .command(tool: "brew", args: ["cleanup", "--prune=all", "-s"]),
                          size: size, owner: .process("brew"))]
    }

    private static func docker(_ ctx: ScanContext) -> [CleanItem] {
        guard let tool = locateTool("docker", in: ctx.env),
              ctx.runner.run(tool, ["info"]).status == 0 else { return [] }
        let r = ctx.runner.run(tool, ["system", "df", "--format", "{{.Type}}\t{{.Reclaimable}}"])
        guard r.status == 0 else { return [] }
        var images: UInt64?, cache: UInt64?
        for line in r.stdout.split(whereSeparator: \.isNewline) {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 2 else { continue }
            switch cols[0].trimmingCharacters(in: .whitespaces) {
            case "Images": images = parseDockerSize(String(cols[1]))
            case "Build Cache": cache = parseDockerSize(String(cols[1]))
            default: break
            }
        }
        var out: [CleanItem] = []
        if let images {
            out.append(CleanItem(category: .developer, title: "Docker: dangling images",
                                 action: .command(tool: "docker", args: ["image", "prune", "-f"]), size: images))
        }
        if let cache {
            out.append(CleanItem(category: .developer, title: "Docker: build cache",
                                 action: .command(tool: "docker", args: ["builder", "prune", "-f"]), size: cache))
        }
        return out
    }

    /// "1.2GB (40%)" -> 1_200_000_000. Decimal units; nil when unparseable.
    public static func parseDockerSize(_ text: String) -> UInt64? {
        var s = text
        if let r = s.range(of: " (") { s = String(s[..<r.lowerBound]) }
        s = s.trimmingCharacters(in: .whitespaces)
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("KB", 1e3), ("kB", 1e3), ("B", 1)]
        for (suffix, mult) in units where s.hasSuffix(suffix) {
            guard let v = Double(s.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)), v >= 0
            else { return nil }
            return UInt64((v * mult).rounded())
        }
        return nil
    }

    private static func simulators(_ ctx: ScanContext) -> [CleanItem] {
        guard let tool = locateTool("xcrun", in: ctx.env) else { return [] }
        let r = ctx.runner.run(tool, ["simctl", "list", "-j", "devices"])
        guard r.status == 0, let json = jsonObject(r.stdout) as? [String: Any],
              let devices = json["devices"] as? [String: Any] else { return [] }
        let base = ctx.env.home.appending(path: "Library/Developer/CoreSimulator/Devices")
        var size: UInt64 = 0
        var found = false
        for case let list as [[String: Any]] in devices.values {
            for d in list where (d["isAvailable"] as? Bool) == false {
                guard let udid = d["udid"] as? String, isSafeComponent(udid) else { continue }
                found = true
                size &+= allocatedSize(of: base.appending(path: udid))
            }
        }
        guard found else { return [] }
        return [CleanItem(category: .developer, title: "Unavailable simulators",
                          action: .command(tool: "xcrun", args: ["simctl", "delete", "unavailable"]), size: size)]
    }

    private static let sdkPlatforms: [(id: String, sdk: String, short: String)] = [
        ("com.apple.platform.iphonesimulator", "iphonesimulator", "iOS"),
        ("com.apple.platform.appletvsimulator", "appletvsimulator", "tvOS"),
        ("com.apple.platform.watchsimulator", "watchsimulator", "watchOS"),
        ("com.apple.platform.xrsimulator", "xrsimulator", "visionOS"),
    ]

    private static func runtimes(_ ctx: ScanContext) -> [CleanItem] {
        guard let tool = locateTool("xcrun", in: ctx.env) else { return [] }
        let r = ctx.runner.run(tool, ["simctl", "runtime", "list", "-j"])
        guard r.status == 0, let json = jsonObject(r.stdout) as? [String: Any] else { return [] }
        var active: [String: String] = [:]   // platform id -> major.minor
        for p in sdkPlatforms {
            let v = ctx.runner.run(tool, ["--sdk", p.sdk, "--show-sdk-version"])
            if v.status == 0, let mm = majorMinor(v.stdout) { active[p.id] = mm }
        }
        var out: [CleanItem] = []
        for key in json.keys.sorted() {
            guard let rt = json[key] as? [String: Any],
                  (rt["deletable"] as? Bool) == true,
                  let id = rt["identifier"] as? String, !id.isEmpty,
                  let version = rt["version"] as? String,
                  let platform = rt["platformIdentifier"] as? String,
                  let p = sdkPlatforms.first(where: { $0.id == platform }),
                  let activeMM = active[platform],          // SDK query failed: offer none
                  let mm = majorMinor(version), mm != activeMM else { continue }
            let bytes = (rt["sizeBytes"] as? NSNumber)?.uint64Value ?? 0
            out.append(CleanItem(category: .developer, title: "Simulator runtime \(p.short) \(version)",
                                 action: .command(tool: "xcrun", args: ["simctl", "runtime", "delete", id]),
                                 size: bytes, defaultSelected: false))
        }
        return out
    }

    private static func pnpm(_ ctx: ScanContext) -> [CleanItem] {
        let store = ctx.env.home.appending(path: "Library/pnpm/store")
        guard locateTool("pnpm", in: ctx.env) != nil, exists(store) else { return [] }
        return [CleanItem(category: .developer, title: "pnpm store",
                          action: .command(tool: "pnpm", args: ["store", "prune"]),
                          size: allocatedSize(of: store), owner: .process("pnpm"))]
    }

    /// Conda's downloaded package tarballs and extracted packages no environment uses.
    private static func conda(_ ctx: ScanContext) -> [CleanItem] {
        guard locateTool("conda", in: ctx.env) != nil else { return [] }
        let pkgs = ["miniconda3/pkgs", "anaconda3/pkgs", "miniforge3/pkgs", ".conda/pkgs"]
            .map { ctx.env.home.appending(path: $0) }.filter(exists)
        guard !pkgs.isEmpty else { return [] }
        return [CleanItem(category: .developer, title: "Conda package cache",
                          action: .command(tool: "conda", args: ["clean", "--all", "--yes"]),
                          size: pkgs.reduce(0) { $0 &+ allocatedSize(of: $1) }, owner: .process("conda"))]
    }

    private static func go(_ ctx: ScanContext) -> [CleanItem] {
        let mod = ctx.env.home.appending(path: "go/pkg/mod")
        guard locateTool("go", in: ctx.env) != nil, exists(mod) else { return [] }
        return [CleanItem(category: .developer, title: "Go module cache",
                          action: .command(tool: "go", args: ["clean", "-modcache"]),
                          size: allocatedSize(of: mod), owner: .process("go"))]
    }

    // MARK: - Snapshots, updates

    private static func snapshots(_ ctx: ScanContext) -> [CleanItem] {
        guard let tool = locateTool("tmutil", in: ctx.env) else { return [] }
        let r = ctx.runner.run(tool, ["listlocalsnapshots", "/"])
        guard r.status == 0 else { return [] }
        let prefix = "com.apple.TimeMachine.", suffix = ".local"
        var out: [CleanItem] = []
        for raw in r.stdout.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(prefix), line.hasSuffix(suffix),
                  line.count > prefix.count + suffix.count else { continue }
            let date = String(line.dropFirst(prefix.count).dropLast(suffix.count))
            guard date.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "-") }) else { continue }
            out.append(CleanItem(category: .snapshots, title: "Snapshot \(date)",
                                 action: .deleteSnapshot(date: date), needsAdmin: true))
        }
        return out
    }

    private static func updates(_ ctx: ScanContext) -> [CleanItem] {
        let dir = ctx.env.root.appending(path: "Library/Updates")
        let rules = PathRules(env: ctx.env)
        let children = entries(dir).map { dir.appending(path: $0) }.filter { rules.check($0) }
        guard !children.isEmpty else { return [] }
        var item = CleanItem(category: .installers, title: "macOS updates", paths: children,
                             action: .deleteContents,
                             size: children.reduce(0) { $0 &+ allocatedSize(of: $1) }, needsAdmin: true)
        // Offered only when softwareupdate positively reports nothing pending; a missing tool,
        // a failing check, or a listed update keeps the downloads.
        var pending = true
        if let tool = locateTool("softwareupdate", in: ctx.env) {
            let r = ctx.runner.run(tool, ["--list"])
            pending = r.status != 0 || r.stdout.contains("* Label:")
        }
        if pending {
            item.disabledReason = "update pending"
            item.defaultSelected = false
        }
        return [item]
    }

    // MARK: - Helpers

    private static func jsonObject(_ s: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(s.utf8))
    }

    private static func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    /// A single path component: no separators, no dot names.
    private static func isSafeComponent(_ s: String) -> Bool {
        !s.isEmpty && !s.contains("/") && s != "." && s != ".." && !s.contains("\n")
    }

    /// "18.2.1" -> "18.2", "17" -> "17.0"; nil when not numeric.
    static func majorMinor(_ v: String) -> String? {
        let parts = v.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard let major = parts.first, Int(major) != nil else { return nil }
        let minor = parts.count > 1 ? String(parts[1]) : "0"
        guard Int(minor) != nil else { return nil }
        return "\(major).\(minor)"
    }
}
