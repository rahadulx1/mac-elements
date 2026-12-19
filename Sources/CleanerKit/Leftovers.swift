import Foundation

/// The bundle id an entry name stands for: strips a leading `TEAMID.` (10 uppercase alphanumerics),
/// a leading `group.`, and a trailing `.plist` / `.savedState` / `.binarycookies`. nil unless the
/// rest is reverse-DNS with at least `minComponents` components (3 for leftover matching; ownership
/// also accepts 2, e.g. `md.obsidian`).
public func normalizeBundleName(_ name: String, minComponents: Int = 3) -> String? {
    var s = stripContainerPrefix(name)
    for suffix in [".plist", ".savedstate", ".binarycookies"] where s.lowercased().hasSuffix(suffix) {
        s = String(s.dropLast(suffix.count))
        break
    }
    let comps = s.split(separator: ".", omittingEmptySubsequences: false)
    guard comps.count >= max(2, minComponents), comps[0].first?.isLetter == true,
          comps.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isBundleIDCharacter) })
    else { return nil }
    return s
}

private func isBundleIDCharacter(_ c: Character) -> Bool {
    c.isASCII && (c.isLetter || c.isNumber || c == "-" || c == "_")
}

/// Drops a leading `TEAMID.` and then a leading `group.` (Group Containers naming).
func stripContainerPrefix(_ name: String) -> String {
    var s = Substring(name)
    if s.count > 11, s[s.index(s.startIndex, offsetBy: 10)] == ".",
       s.prefix(10).allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) {
        s = s.dropFirst(11)
    }
    if s.lowercased().hasPrefix("group.") { s = s.dropFirst(6) }
    return String(s)
}

/// Conservative "is this entry from an app that's gone?" check (spec 10).
public struct LeftoverMatcher: Sendable {
    private var products: Set<String> = []   // first three components, lowercased
    private var vendors: Set<String> = []    // first two components, lowercased

    public init(installed: Set<String>) {
        for id in installed {
            let c = id.lowercased().split(separator: ".")
            if c.count >= 2 { vendors.insert(c.prefix(2).joined(separator: ".")) }
            if c.count >= 3 { products.insert(c.prefix(3).joined(separator: ".")) }
        }
    }

    /// Apple data whose name doesn't start with `com.apple.` (lowercased prefixes).
    public static let appleDomainPrefixes = ["org.cups.", "systemgroup.", "com.apple"]

    /// Reverse-DNS, not Apple's (no `com.apple.` anywhere, no Apple domain prefix), and nothing
    /// installed shares its product or vendor prefix.
    public func isLeftover(_ entryName: String) -> Bool {
        let raw = entryName.lowercased()
        guard !raw.contains("com.apple."), let id = normalizeBundleName(entryName)?.lowercased() else { return false }
        if Self.appleDomainPrefixes.contains(where: { raw.hasPrefix($0) || id.hasPrefix($0) }) { return false }
        let c = id.split(separator: ".")
        return !products.contains(c.prefix(3).joined(separator: "."))
            && !vendors.contains(c.prefix(2).joined(separator: "."))
    }
}

/// Bundle ids of everything installed, for the leftover matcher.
public enum InstalledApps {
    public static let spotlightQuery = "kMDItemContentType == 'com.apple.application-bundle'"
    /// Fewer ids than this means the list can't be trusted.
    public static let minimumCount = 20

    /// Spotlight's app list plus a direct scan of the usual app folders, each app's nested
    /// `.app`/`.appex` bundles included. nil when Spotlight fails or its own results yield fewer
    /// than `minimumCount` ids (the direct scan only supplements a trustworthy Spotlight list).
    public static func collect(env: CleanerEnvironment, runner: CommandRunner) -> Set<String>? {
        inventory(env: env, runner: runner)?.ids
    }

    /// `collect`, plus every app's file name and the words of its names, executable and id.
    public static func inventory(env: CleanerEnvironment, runner: CommandRunner) -> AppInventory? {
        let result = runner.run("/usr/bin/mdfind", [spotlightQuery])
        guard result.status == 0 else { return nil }
        let spotlightApps = result.stdout.split(separator: "\n").filter { $0.hasPrefix("/") }
            .map { URL(fileURLWithPath: String($0)) }
        let spotlightIDs = Set(spotlightApps.flatMap(appIDs))
        guard spotlightIDs.count >= minimumCount else { return nil }
        var apps = spotlightApps
        let folders = [env.root / "Applications", env.home / "Applications", env.root / "System/Applications",
                       env.root / "System/Library/CoreServices", env.root / "Applications/Setapp"]
        for dir in folders {
            apps += entries(dir).filter { $0.lowercased().hasSuffix(".app") }.map { dir / $0 }
        }
        var ids: Set<String> = []
        var inv = AppInventory()
        for app in apps {
            let appIDs = appIDs(app)
            ids.formUnion(appIDs)
            inv.appNames.insert(app.lastPathComponent.lowercased())
            inv.tokens.formUnion(nameTokens(app.deletingPathExtension().lastPathComponent))
            for id in appIDs { inv.tokens.formUnion(nameTokens(id)) }
            if let info = Bundle(url: app)?.infoDictionary {
                for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
                    if let v = info[key] as? String { inv.tokens.formUnion(nameTokens(v)) }
                }
            }
            guard Bundle(url: app)?.bundleIdentifier != nil else { continue }   // wrapper or not a bundle
            for sub in ["Contents/Applications", "Contents/PlugIns", "Contents/Library/LoginItems"] {
                for name in entries(app / sub) {
                    let n = name.lowercased()
                    guard n.hasSuffix(".app") || n.hasSuffix(".appex") else { continue }
                    if let nested = Bundle(url: app / sub / name)?.bundleIdentifier { ids.insert(nested) }
                }
            }
        }
        inv.ids = ids
        return inv
    }

    /// The app's bundle id; for an iOS/iPadOS app on Apple Silicon (`X.app/Wrapper/<Y>.app`,
    /// `X.app/WrappedBundle` → that), the wrapped bundle's id instead.
    static func appIDs(_ app: URL) -> [String] {
        if let id = Bundle(url: app)?.bundleIdentifier { return [id] }
        var ids: Set<String> = []
        let wrapper = app / "Wrapper"
        for name in entries(wrapper) where name.lowercased().hasSuffix(".app") {
            if let id = Bundle(url: wrapper / name)?.bundleIdentifier { ids.insert(id) }
        }
        let link = app / "WrappedBundle"
        if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) {
            let target = dest.hasPrefix("/") ? URL(fileURLWithPath: dest) : app / dest
            if let id = Bundle(url: target.standardizedFileURL)?.bundleIdentifier { ids.insert(id) }
        }
        return ids.sorted()
    }
}

/// A launchd plist's label and whether its program is known to be gone.
struct LaunchAgentInfo {
    var label: String?
    /// True only when `Program` / `ProgramArguments[0]` is set and that path doesn't exist.
    var programGone: Bool

    init(contentsOf url: URL) {
        let dict = (try? Data(contentsOf: url))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        label = dict?["Label"] as? String
        let program = dict?["Program"] as? String ?? (dict?["ProgramArguments"] as? [String])?.first
        if let program, program.hasPrefix("/") {
            var st = stat()
            programGone = lstat(program, &st) != 0 && errno == ENOENT
        } else {
            programGone = false
        }
    }
}
