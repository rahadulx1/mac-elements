import Foundation
import CleanerKit

/// Canned-response runner keyed by "<tool> <args joined by space>"; records calls.
final class FakeRunner: CommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var _responses: [String: (status: Int32, stdout: String)]
    private var _calls: [String] = []

    init(_ responses: [String: (status: Int32, stdout: String)] = [:]) { _responses = responses }

    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }

    func set(_ key: String, status: Int32 = 0, stdout: String = "") {
        lock.lock(); _responses[key] = (status, stdout); lock.unlock()
    }

    func run(_ executable: String, _ args: [String]) -> (status: Int32, stdout: String) {
        let key = ([executable] + args).joined(separator: " ")
        lock.lock(); defer { lock.unlock() }
        _calls.append(key)
        return _responses[key] ?? (127, "")
    }
}

/// Temp dir with home/, root/, tmp/, volumes/. Note: lives under /var -> /private/var symlink.
struct FakeHome {
    let base: URL
    let home: URL, root: URL, tmp: URL, volumes: URL
    let runner = FakeRunner()

    init() {
        let fm = FileManager.default
        base = fm.temporaryDirectory.appending(path: "CleanerKitTests-\(UUID().uuidString)")
        home = base.appending(path: "home")
        root = base.appending(path: "root")
        tmp = base.appending(path: "tmp")
        volumes = base.appending(path: "volumes")
        for d in [home, root, tmp, volumes] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }

    var env: CleanerEnvironment {
        CleanerEnvironment(home: home, root: root, tmp: tmp, volumes: volumes, uid: getuid(),
                           ownBundleID: "com.local.elements", toolSearchPaths: [])
    }

    @discardableResult
    func file(_ rel: String, bytes: Int, in dir: URL? = nil) -> URL {
        let url = (dir ?? home).appending(path: rel)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data(count: bytes))
        return url
    }

    @discardableResult
    func dir(_ rel: String, in dir: URL? = nil) -> URL {
        let url = (dir ?? home).appending(path: rel)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func symlink(_ rel: String, to target: URL, in dir: URL? = nil) -> URL {
        let url = (dir ?? home).appending(path: rel)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        return url
    }

    func cleanup() { try? FileManager.default.removeItem(at: base) }
}

/// `home/"Library/Caches/x"` shorthand.
func / (lhs: URL, rhs: String) -> URL { lhs.appending(path: rhs) }
