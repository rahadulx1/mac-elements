import Foundation
@testable import CleanerKit

/// Tests of internal hooks (injected owner lookups, device checks) that can't be staged as a
/// non-root user in FakeHome.
func internalTests() {
    test("lstatOwnerReadsTheOwner") {
        let h = FakeHome(); defer { h.cleanup() }
        expectEqual(Catalog.lstatOwner(h.root), getuid())
        expect(Catalog.lstatOwner(h.root/"missing") == nil)
    }
    test("removeLeafRechecksTheBoundPath") {
        let h = FakeHome(); defer { h.cleanup() }
        let rules = PathRules(env: h.env, appBundle: URL(fileURLWithPath: "/nonexistent/Elements.app"))
        let target = h.file("Library/Caches/com.vendor.a/blob", bytes: 10).deletingLastPathComponent()
        let resolved = realParent(target)
        var seen: [String] = []
        // Passes the first check, refused on the path actually bound: nothing is removed.
        let refused = Cleaner.removeLeaf(target, rules: rules, check: { u in
            seen.append(u.path); return seen.count == 1
        })
        expectEqual(refused, Cleaner.notAllowedReason)
        expectEqual(seen, [target.path, resolved])
        expect(FileManager.default.fileExists(atPath: target.path))
        seen = []
        expectEqual(Cleaner.removeLeaf(target, rules: rules, check: { u in seen.append(u.path); return rules.check(u) }), nil)
        expectEqual(seen, [target.path, resolved])
        expect(!FileManager.default.fileExists(atPath: target.path))
    }
    test("removeLeafNeverCrossesFilesystems") {
        let h = FakeHome(); defer { h.cleanup() }
        let rules = PathRules(env: h.env, appBundle: URL(fileURLWithPath: "/nonexistent/Elements.app"))
        let leaf = h.home/"Library/Caches/com.vendor.a"
        let kept = h.file("Library/Caches/com.vendor.a/a/mnt/file", bytes: 10)
        let gone = h.file("Library/Caches/com.vendor.a/b/file", bytes: 10)
        let mnt = inode(h.home/"Library/Caches/com.vendor.a/a/mnt")
        // Seen as another device from the start (fstatat before descending).
        let e = Cleaner.removeLeaf(leaf, rules: rules, device: { $0.st_ino == mnt ? 999 : $0.st_dev })
        expectEqual(e, Cleaner.differentFilesystemReason)
        expect(FileManager.default.fileExists(atPath: kept.path), "other filesystem untouched")
        expect(!FileManager.default.fileExists(atPath: gone.path))
        // Swapped for a mount after the first look: the fstat of the opened folder catches it.
        var looks = 0
        let e2 = Cleaner.removeLeaf(leaf, rules: rules, device: { st in
            guard st.st_ino == mnt else { return st.st_dev }
            looks += 1
            return looks >= 2 ? 999 : st.st_dev
        })
        expectEqual(e2, Cleaner.differentFilesystemReason)
        expect(looks >= 2)
        expect(FileManager.default.fileExists(atPath: kept.path))
        // A leaf that is itself another filesystem is refused whole.
        let leafIno = inode(leaf)
        expectEqual(Cleaner.removeLeaf(leaf, rules: rules, device: { $0.st_ino == leafIno ? 999 : $0.st_dev }),
                    Cleaner.differentFilesystemReason)
        expect(FileManager.default.fileExists(atPath: kept.path))
        // Same device everywhere: all gone.
        expectEqual(Cleaner.removeLeaf(leaf, rules: rules), nil)
        expect(!FileManager.default.fileExists(atPath: leaf.path))
    }
}

private func inode(_ u: URL) -> ino_t {
    var st = stat()
    _ = lstat(u.path, &st)
    return st.st_ino
}

/// realpath of the parent + "/" + leaf.
private func realParent(_ u: URL) -> String {
    guard let r = realpath(u.deletingLastPathComponent().path, nil) else { return u.path }
    defer { free(r) }
    return String(cString: r) + "/" + u.lastPathComponent
}
