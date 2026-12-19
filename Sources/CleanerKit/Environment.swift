import Foundation

public struct CleanerEnvironment: Sendable {
    public var home: URL
    public var root: URL
    public var tmp: URL
    public var volumes: URL
    public var uid: uid_t
    public var ownBundleID: String
    public var toolSearchPaths: [String]

    public init(home: URL, root: URL, tmp: URL, volumes: URL, uid: uid_t,
                ownBundleID: String = "com.local.elements", toolSearchPaths: [String]) {
        self.home = home; self.root = root; self.tmp = tmp; self.volumes = volumes
        self.uid = uid; self.ownBundleID = ownBundleID; self.toolSearchPaths = toolSearchPaths
    }

    public static func live() -> CleanerEnvironment {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let raw = ["/opt/homebrew/bin", "/usr/local/bin", "~/.cargo/bin", "~/go/bin",
                   "/usr/local/go/bin", "~/.bun/bin", "~/Library/pnpm", "~/.local/share/pnpm", "/usr/bin", "/usr/sbin",
                   "~/miniconda3/bin", "~/anaconda3/bin", "~/miniforge3/bin", "/opt/homebrew/Caskroom/miniconda/base/bin"]
        let paths = raw.map { p in
            p.hasPrefix("~/") ? home.appending(path: String(p.dropFirst(2))).path : p
        }
        return CleanerEnvironment(
            home: home,
            root: URL(fileURLWithPath: "/"),
            tmp: URL(fileURLWithPath: NSTemporaryDirectory()),
            volumes: URL(fileURLWithPath: "/Volumes"),
            uid: getuid(),
            ownBundleID: "com.local.elements",
            toolSearchPaths: paths)
    }
}

/// First executable match for `name` across `env.toolSearchPaths`.
public func locateTool(_ name: String, in env: CleanerEnvironment) -> String? {
    for dir in env.toolSearchPaths {
        let candidate = (dir as NSString).appendingPathComponent(name)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: candidate, isDirectory: &isDir), !isDir.boolValue,
           FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
    }
    return nil
}
