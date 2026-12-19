import Foundation

/// Junk that is cleaned through the tools' own commands (brew, docker, simctl, pnpm, go,
/// conda), run as the user. Tools are located via `env.toolSearchPaths` and run through
/// `ctx.runner`; a missing tool or failing command yields no item. Never throws.
public enum ToolItems {
    /// What each tool cleans, as a home-relative path; its category comes from `Catalog.devCategory(for:)`.
    static let toolPaths: [String: String] = [
        "brew": "Library/Caches/Homebrew", "docker": ".docker", "xcrun": "Library/Developer/CoreSimulator",
        "pnpm": "Library/pnpm/store", "go": "go/pkg/mod", "conda": ".conda",
    ]

    static func category(ofTool tool: String) -> CategoryID {
        toolPaths[tool].flatMap(Catalog.devCategory(for:)) ?? .developer
    }

    public static func items(_ c: CategoryID, _ ctx: ScanContext) -> [CleanItem] {
        var out: [CleanItem] = []
        for (tool, make) in finders where category(ofTool: tool) == c { out += make(ctx) }
        return out
    }

    /// Per tool, in display order; only the tools of the asked-for category run.
    private static let finders: [(String, (ScanContext) -> [CleanItem])] = [
        ("brew", brew), ("docker", docker), ("xcrun", { simulators($0) + runtimes($0) }),
        ("pnpm", pnpm), ("go", go), ("conda", conda),
    ]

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
        return [CleanItem(category: category(ofTool: "brew"), title: "Homebrew: old versions",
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
            out.append(CleanItem(category: category(ofTool: "docker"), title: "Docker: dangling images",
                                 action: .command(tool: "docker", args: ["image", "prune", "-f"]), size: images))
        }
        if let cache {
            out.append(CleanItem(category: category(ofTool: "docker"), title: "Docker: build cache",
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
        return [CleanItem(category: category(ofTool: "xcrun"), title: "Unavailable simulators",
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
            out.append(CleanItem(category: category(ofTool: "xcrun"), title: "Simulator runtime \(p.short) \(version)",
                                 action: .command(tool: "xcrun", args: ["simctl", "runtime", "delete", id]),
                                 size: bytes, defaultSelected: false))
        }
        return out
    }

    private static func pnpm(_ ctx: ScanContext) -> [CleanItem] {
        let store = ctx.env.home.appending(path: "Library/pnpm/store")
        guard locateTool("pnpm", in: ctx.env) != nil, exists(store) else { return [] }
        return [CleanItem(category: category(ofTool: "pnpm"), title: "pnpm store (unused packages)",
                          action: .command(tool: "pnpm", args: ["store", "prune"]),
                          size: allocatedSize(of: store), owner: .process("pnpm"))]
    }

    /// Conda's downloaded package tarballs and extracted packages no environment uses.
    private static func conda(_ ctx: ScanContext) -> [CleanItem] {
        guard locateTool("conda", in: ctx.env) != nil else { return [] }
        let pkgs = ["miniconda3/pkgs", "anaconda3/pkgs", "miniforge3/pkgs", ".conda/pkgs"]
            .map { ctx.env.home.appending(path: $0) }.filter(exists)
        guard !pkgs.isEmpty else { return [] }
        return [CleanItem(category: category(ofTool: "conda"), title: "Conda package cache",
                          action: .command(tool: "conda", args: ["clean", "--all", "--yes"]),
                          size: pkgs.reduce(0) { $0 &+ allocatedSize(of: $1) }, owner: .process("conda"))]
    }

    private static func go(_ ctx: ScanContext) -> [CleanItem] {
        let mod = ctx.env.home.appending(path: "go/pkg/mod")
        guard locateTool("go", in: ctx.env) != nil, exists(mod) else { return [] }
        return [CleanItem(category: category(ofTool: "go"), title: "Go module cache",
                          action: .command(tool: "go", args: ["clean", "-modcache"]),
                          size: allocatedSize(of: mod), owner: .process("go"))]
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
