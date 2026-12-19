import Foundation
import CleanerKit

/// Records trash calls instead of filling the real Trash.
private final class TrashLog: @unchecked Sendable {
    var urls: [URL] = []
    func trash(_ url: URL) throws { urls.append(url) }
}

private func exists(_ url: URL) -> Bool {
    var st = stat()
    return lstat(url.path, &st) == 0
}

/// realpath of the parent + the leaf (temp dirs live behind the /var symlink).
private func real(_ url: URL) -> String {
    let parent = url.deletingLastPathComponent().path
    guard let r = realpath(parent, nil) else { return url.path }
    defer { free(r) }
    return String(cString: r) + "/" + url.lastPathComponent
}

private struct Setup {
    let h: FakeHome
    let ctx: ScanContext
    let rules: PathRules
    init(running: RunningSet = RunningSet(), toolDir: URL? = nil) {
        h = FakeHome()
        var env = h.env
        if let toolDir { env.toolSearchPaths = [toolDir.path] }
        ctx = ScanContext(env: env, hasFullDiskAccess: true, running: running, runner: h.runner)
        rules = PathRules(env: env, appBundle: URL(fileURLWithPath: "/nonexistent/Elements.app"))
    }
    func clean(_ items: [CleanItem], dryRun: Bool = false, trash: TrashLog = TrashLog()) -> CleanReport {
        Cleaner.clean(items, ctx: ctx, rules: rules, dryRun: dryRun, trash: trash.trash)
    }
}

final class ProgressLog: @unchecked Sendable {
    var events: [CleanProgress] = []
    func record(_ p: CleanProgress) { events.append(p) }
}

func deleterTests() {
    test("deletesSelectedUserItems") {
        let s = Setup(); defer { s.h.cleanup() }
        let a = s.h.file("Library/Caches/com.vendor.a/blob", bytes: 5000)
        let sibling = s.h.file("Library/Caches/com.vendor.b/blob", bytes: 100)
        let target = s.h.home / "Library/Caches/com.vendor.a"
        let size = allocatedSize(of: target)
        let item = CleanItem(category: .userCaches, title: "A", paths: [target], action: .deleteContents, size: size)
        let r = s.clean([item])
        expect(!exists(target), "target gone")
        expect(!exists(a))
        expect(exists(sibling), "sibling kept")
        expect(exists(s.h.home / "Library/Caches"), "root kept")
        expectEqual(r.freedBytes, size)
        expect(size > 0)
        expect(r.skipped.isEmpty, "\(r.skipped)")
    }
    test("deleteSymlinkKeepsTarget") {
        let s = Setup(); defer { s.h.cleanup() }
        let keep = s.h.file("Documents/keep.txt", bytes: 10)
        let link = s.h.symlink("Library/Caches/link", to: keep)
        let dirLink = s.h.symlink("Library/Caches/dirlink", to: s.h.home / "Documents")
        // A real folder holding a link to a protected folder: the link goes, the target stays.
        let inner = s.h.symlink("Library/Caches/com.x/docs", to: s.h.home / "Documents")
        s.h.file("Library/Caches/com.x/data", bytes: 10)
        let items = [link, dirLink, s.h.home / "Library/Caches/com.x"].map {
            CleanItem(category: .userCaches, title: $0.lastPathComponent, paths: [$0], action: .deleteContents, size: 1)
        }
        let r = s.clean(items)
        expect(!exists(link) && !exists(dirLink) && !exists(inner), "links removed")
        expect(!exists(s.h.home / "Library/Caches/com.x"))
        expect(exists(keep), "target kept")
        expect(exists(s.h.home / "Documents"))
        expectEqual(r.freedBytes, 3)
        expect(r.skipped.isEmpty, "\(r.skipped)")
    }
    test("rulesRecheckedAtDelete") {
        let s = Setup(); defer { s.h.cleanup() }
        let x = s.h.file("Documents/x", bytes: 10)
        let viaLinkedParent = s.h.symlink("Library/Caches/docs", to: s.h.home / "Documents")
        let item = CleanItem(category: .userCaches, title: "X", paths: [x], action: .deleteContents, size: 10)
        let item2 = CleanItem(category: .userCaches, title: "Y", paths: [viaLinkedParent / "x"],
                              action: .deleteContents, size: 10)
        let r = s.clean([item, item2])
        expect(exists(x), "not deleted")
        expectEqual(r.freedBytes, 0)
        expectEqual(r.skipped.map(\.item), ["X", "Y"])
        expectEqual(r.skipped.map(\.reason), ["not allowed", "not allowed"])
    }
    test("itemThatStartedRunningIsDeferredUntilItQuits") {
        let s = Setup(running: RunningSet(bundleIDs: ["com.foo.App"])); defer { s.h.cleanup() }
        let f = s.h.file("Library/Caches/com.foo.app/blob", bytes: 10)
        let item = CleanItem(category: .userCaches, title: "Foo", paths: [s.h.home / "Library/Caches/com.foo.app"],
                             action: .deleteContents, size: 10, owner: .bundleID("com.foo.app"))
        // No owner recorded: derived from the path at clean time.
        let g = s.h.file("Library/Caches/com.foo.App/x/blob", bytes: 10)
        let item2 = CleanItem(category: .userCaches, title: "Foo2", paths: [s.h.home / "Library/Caches/com.foo.App/x"],
                              action: .deleteContents, size: 10)
        let r = s.clean([item, item2])
        expect(exists(f) && exists(g), "still there")
        expectEqual(r.skipped.count, 0)
        expectEqual(r.deferred.map(\.title), ["Foo", "Foo2"])
        expectEqual(r.freedBytes, 0)
    }
    test("crashReportsAndLogsAreCleanedWhileTheAppIsOpen") {
        let s = Setup(running: RunningSet(bundleIDs: ["com.google.Chrome"])); defer { s.h.cleanup() }
        let crash = s.h.file("Library/Application Support/Google/Chrome/Crashpad/completed/r.dmp", bytes: 10)
        let log = s.h.file("Library/Logs/Google/x.log", bytes: 10).deletingLastPathComponent()
        let items = [
            CleanItem(category: .browsers, title: "Chrome — Crashpad/completed", paths: [crash],
                      action: .deleteContents, size: 10, owner: .bundleID("com.google.Chrome")),
            CleanItem(category: .logs, title: "Google", paths: [log], action: .deleteContents, size: 10,
                      owner: .bundleID("com.google.Chrome")),
        ]
        expect(items.allSatisfy(\.safeWhileOpen))
        let r = s.clean(items)
        expect(!exists(crash) && !exists(log))
        expectEqual(r.deferred.count, 0)
        expectEqual(r.freedBytes, 20)
    }
    test("leftoversGoToTrash") {
        let s = Setup(); defer { s.h.cleanup() }
        let d = s.h.dir("Library/Application Support/OldApp")
        s.h.file("Library/Application Support/OldApp/data", bytes: 10)
        let denied = s.h.dir("Library/Application Support/com.apple.thing")
        let log = TrashLog()
        let items = [
            CleanItem(category: .leftovers, title: "OldApp", paths: [d], action: .trash, size: 10),
            CleanItem(category: .leftovers, title: "Apple", paths: [denied], action: .trash, size: 10),
        ]
        let r = s.clean(items, trash: log)
        expectEqual(log.urls, [d])
        expect(exists(d), "nothing hard-deleted")
        expectEqual(r.freedBytes, 10)
        expectEqual(r.skipped.map(\.item), ["Apple"])
    }
    test("trashFailureIsRecorded") {
        let s = Setup(); defer { s.h.cleanup() }
        let d = s.h.dir("Library/Application Support/OldApp")
        struct Boom: Error {}
        let r = Cleaner.clean([CleanItem(category: .leftovers, title: "OldApp", paths: [d], action: .trash, size: 10)],
                              ctx: s.ctx, rules: s.rules, dryRun: false, trash: { _ in throw Boom() })
        expectEqual(r.freedBytes, 0)
        expectEqual(r.skipped.map(\.item), ["OldApp"])
    }
    test("commandItemsRunLocatedTool") {
        let h0 = FakeHome(); defer { h0.cleanup() }
        let bin = h0.dir("bin", in: h0.base)
        let brew = bin / "brew"
        FileManager.default.createFile(atPath: brew.path, contents: Data("#!/bin/sh\n".utf8))
        chmod(brew.path, 0o755)
        let s = Setup(toolDir: bin); defer { s.h.cleanup() }
        s.h.runner.set("\(brew.path) cleanup -s", status: 0)
        s.h.runner.set("\(brew.path) bad", status: 3)
        let items = [
            CleanItem(category: .developer, title: "Brew", action: .command(tool: "brew", args: ["cleanup", "-s"]), size: 7),
            CleanItem(category: .developer, title: "Bad", action: .command(tool: "brew", args: ["bad"]), size: 5),
            CleanItem(category: .developer, title: "Docker", action: .command(tool: "docker", args: ["x"]), size: 5),
        ]
        let r = s.clean(items)
        expectEqual(s.h.runner.calls, ["\(brew.path) cleanup -s", "\(brew.path) bad"])
        expectEqual(r.freedBytes, 7)
        expectEqual(r.skipped.map(\.item), ["Bad", "Docker"])
        expectEqual(r.skipped.map(\.reason), ["exit 3", "tool not found"])
    }
    test("dryRunDeletesNothing") {
        let s = Setup(); defer { s.h.cleanup() }
        let u = s.h.file("Library/Caches/com.vendor.u/blob", bytes: 10).deletingLastPathComponent()
        let left = s.h.dir("Library/Application Support/OldApp")
        let log = TrashLog()
        let items = [
            CleanItem(category: .userCaches, title: "U", paths: [u], action: .deleteContents, size: 10),
            CleanItem(category: .leftovers, title: "L", paths: [left], action: .trash, size: 10),
            CleanItem(category: .developer, title: "C", action: .command(tool: "sh", args: ["-c", "true"]), size: 10),
        ]
        var env = s.ctx.env
        env.toolSearchPaths = ["/bin"]
        let ctx = ScanContext(env: env, hasFullDiskAccess: true, runner: s.h.runner)
        let r = Cleaner.clean(items, ctx: ctx, rules: s.rules, dryRun: true, trash: log.trash)
        expect(exists(u) && exists(left))
        expectEqual(log.urls, [])
        expectEqual(s.h.runner.calls, [])
        expectEqual(r.freedBytes, 0)
        expect(r.skipped.isEmpty, "\(r.skipped)")
        // The preview lists every action, so the app can show it without a console.
        expectEqual(r.preview, [
            "Remove \(u.path)",
            "Move to Trash \(left.path)",
            "Run sh -c true",
        ])
        expectEqual(r.previewBytes, 30)
    }
    test("progressReportsEachItemInOrder") {
        let s = Setup(); defer { s.h.cleanup() }
        let a = s.h.file("Library/Caches/com.vendor.a/blob", bytes: 10).deletingLastPathComponent()
        let b = s.h.file("Library/Caches/com.vendor.b/blob", bytes: 10).deletingLastPathComponent()
        let items = [
            CleanItem(category: .userCaches, title: "A", paths: [a], action: .deleteContents, size: 10),
            CleanItem(category: .userCaches, title: "B", paths: [b], action: .deleteContents, size: 20),
        ]
        let log = ProgressLog()
        let r = Cleaner.clean(items, ctx: s.ctx, rules: s.rules, dryRun: false, progress: log.record)
        expectEqual(log.events.map(\.current), ["A", "B", ""])
        expectEqual(log.events.map(\.done), [0, 1, 2])
        expect(log.events.allSatisfy { $0.total == 2 })
        expectEqual(log.events.last?.freedBytes, 30)
        expectEqual(r.freedBytes, 30)
    }
    test("brewRunsBeforeTheHomebrewCacheIsEmptied") {
        // `brew cleanup` rebuilds part of its cache; run it first so the emptied cache stays empty.
        let h0 = FakeHome(); defer { h0.cleanup() }
        let bin = h0.dir("bin", in: h0.base)
        for tool in ["brew", "docker"] {
            FileManager.default.createFile(atPath: (bin / tool).path, contents: Data("#!/bin/sh\n".utf8))
            chmod((bin / tool).path, 0o755)
        }
        let s = Setup(toolDir: bin); defer { s.h.cleanup() }
        let cache = s.h.file("Library/Caches/Homebrew/api/formula.jws.json", bytes: 10).deletingLastPathComponent()
        let probe = CacheProbeRunner(watching: cache)
        let ctx = ScanContext(env: s.ctx.env, hasFullDiskAccess: true, runner: probe)
        let items = [
            CleanItem(category: .developer, title: "Homebrew cache", paths: [cache], action: .deleteContents, size: 10),
            CleanItem(category: .developer, title: "Docker", action: .command(tool: "docker", args: ["prune"]), size: 1),
            CleanItem(category: .developer, title: "Homebrew: old versions",
                      action: .command(tool: "brew", args: ["cleanup", "--prune=all", "-s"]), size: 5),
        ]
        let log = ProgressLog()
        let r = Cleaner.clean(items, ctx: ctx, rules: s.rules, dryRun: false, progress: log.record)
        expectEqual(probe.calls.map(\.tool), ["brew", "docker"])
        expectEqual(probe.calls.map(\.cacheExisted), [true, false])   // brew before the delete, docker after
        expect(!exists(cache))
        expectEqual(log.events.map(\.current), ["Homebrew: old versions", "Homebrew cache", "Docker", ""])
        expectEqual(log.events.map(\.done), [0, 1, 2, 3])
        expectEqual(r.freedBytes, 16)
        expect(r.skipped.isEmpty, "\(r.skipped)")
    }
}

/// Records, for each command, its tool name and whether `watching` still existed when it ran.
private final class CacheProbeRunner: CommandRunner, @unchecked Sendable {
    let watching: URL
    var calls: [(tool: String, cacheExisted: Bool)] = []
    init(watching: URL) { self.watching = watching }
    func run(_ executable: String, _ args: [String]) -> (status: Int32, stdout: String) {
        calls.append((URL(fileURLWithPath: executable).lastPathComponent, exists(watching)))
        return (0, "")
    }
}
