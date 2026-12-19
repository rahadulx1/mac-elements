import Foundation
import CleanerKit

/// Records admin calls; can read the manifest while it exists.
private final class FakeAdmin: AdminRunner, @unchecked Sendable {
    private let lock = NSLock()
    private let result: AdminResult
    private var _calls: [(script: String, manifest: String, text: String, mode: mode_t)] = []

    init(_ result: AdminResult = .ok) { self.result = result }

    var calls: [(script: String, manifest: String, text: String, mode: mode_t)] {
        lock.lock(); defer { lock.unlock() }; return _calls
    }

    func run(scriptPath: String, manifestPath: String) -> AdminResult {
        let text = (try? String(contentsOfFile: manifestPath, encoding: .utf8)) ?? ""
        var st = stat()
        let mode: mode_t = lstat(manifestPath, &st) == 0 ? st.st_mode & 0o777 : 0
        lock.lock(); _calls.append((scriptPath, manifestPath, text, mode)); lock.unlock()
        return result
    }
}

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
    let script: URL
    init(running: RunningSet = RunningSet(), toolDir: URL? = nil) {
        h = FakeHome()
        var env = h.env
        if let toolDir { env.toolSearchPaths = [toolDir.path] }
        ctx = ScanContext(env: env, hasFullDiskAccess: true, running: running, runner: h.runner)
        rules = PathRules(env: env, appBundle: URL(fileURLWithPath: "/nonexistent/Elements.app"))
        script = h.file("clean-admin.sh", bytes: 10, in: h.base)
    }
    func clean(_ items: [CleanItem], admin: AdminRunner = FakeAdmin(), dryRun: Bool = false,
               trash: TrashLog = TrashLog()) -> CleanReport {
        Cleaner.clean(items, ctx: ctx, rules: rules, admin: admin, adminScript: script, dryRun: dryRun,
                      trash: trash.trash)
    }
}

private func manifestFiles(in tmp: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? []).filter { $0.hasPrefix("elements-clean-") }
}

private let adminScriptPath: String = {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Resources/clean-admin.sh").path
}()

/// Runs Resources/clean-admin.sh with stub RM/TMUTIL/FIND that only record their arguments.
/// Never as root: as root the script ignores the overrides and would use the real tools.
private func runAdminScript(_ manifest: String, bashFlags: [String] = [], extraEnv: (URL) -> [String: String] = { _ in [:] })
    -> (status: Int32, stderr: String, rm: String, tmutil: String, pwned: Bool, find: String, rmPath: String,
        purge: String)? {
    guard getuid() != 0, geteuid() != 0 else { print("  skip: admin script tests never run as root"); return nil }
    let h = FakeHome(); defer { h.cleanup() }
    let rmLog = h.base / "rm.log", tmLog = h.base / "tmutil.log", findLog = h.base / "find.log"
    func stub(_ name: String, _ log: URL) -> URL {
        let u = h.base / name
        let body = "#!/bin/bash\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done >> '\(log.path)'\n"
        FileManager.default.createFile(atPath: u.path, contents: Data(body.utf8))
        chmod(u.path, 0o755)
        return u
    }
    let rm = stub("rm-stub", rmLog), tm = stub("tmutil-stub", tmLog), find = stub("find-stub", findLog)
    let purgeLog = h.base / "purge.log"
    let purge = h.base / "purge-stub"
    FileManager.default.createFile(atPath: purge.path,
                                   contents: Data("#!/bin/bash\necho called >> '\(purgeLog.path)'\n".utf8))
    chmod(purge.path, 0o755)
    let m = h.base / "manifest.txt"
    FileManager.default.createFile(atPath: m.path, contents: Data(manifest.utf8))
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = bashFlags + [adminScriptPath, m.path]
    var env = ProcessInfo.processInfo.environment
    env.merge(extraEnv(h.base)) { _, new in new }
    env["RM"] = rm.path
    env["TMUTIL"] = tm.path
    env["FIND"] = find.path
    env["PURGE"] = purge.path
    p.environment = env
    let err = Pipe()
    p.standardError = err
    p.standardOutput = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let read = { (u: URL) in (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
    return (p.terminationStatus, String(decoding: data, as: UTF8.self), read(rmLog), read(tmLog),
            exists(h.base / "pwned"), read(findLog), rm.path, read(purgeLog))
}

/// Records each manifest's contents at call time.
final class RecordingAdmin: AdminRunner, @unchecked Sendable {
    var manifests: [String] = []
    let result: AdminResult
    init(result: AdminResult = .ok) { self.result = result }
    func run(scriptPath: String, manifestPath: String) -> AdminResult {
        manifests.append((try? String(contentsOfFile: manifestPath, encoding: .utf8)) ?? "")
        return result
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
        expect(!r.adminCancelled)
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
    test("freeMemoryAddsOnePurgeLineEvenWithoutAdminItems") {
        let s = Setup(); defer { s.h.cleanup() }
        let admin = RecordingAdmin()
        let r = Cleaner.clean([], ctx: s.ctx, rules: s.rules, admin: admin, adminScript: s.script, dryRun: false,
                              freeMemory: true)
        expectEqual(admin.manifests, ["purge\tmemory\n"])
        expect(r.memoryPurged)
        let p = Cleaner.clean([], ctx: s.ctx, rules: s.rules, admin: RecordingAdmin(), adminScript: s.script,
                              dryRun: true, freeMemory: true)
        expectEqual(p.preview, ["Free up memory (purge)"])
        let c = RecordingAdmin(result: .cancelled)
        let rc = Cleaner.clean([], ctx: s.ctx, rules: s.rules, admin: c, adminScript: s.script, dryRun: false,
                               freeMemory: true)
        expect(!rc.memoryPurged && rc.adminCancelled)
    }
    test("adminScriptPurgesMemory") {
        guard let r = runAdminScript("purge\tmemory\npurge\t/etc\n") else { return }
        expectEqual(r.purge, "called\n")
        expect(r.stderr.contains("rejected: purge\t/etc\n"), r.stderr)
        guard let su = runAdminScript("purge\tmemory\n", extraEnv: { _ in ["SUDO_UID": "501"] }) else { return }
        expectEqual(su.purge, "called\n")     // allowed on the passwordless route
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
                              ctx: s.ctx, rules: s.rules, admin: FakeAdmin(), adminScript: s.script, dryRun: false,
                              trash: { _ in throw Boom() })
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
    test("manifestRejectsNewlineAndRelative") {
        let s = Setup(); defer { s.h.cleanup() }
        s.h.dir("Library/Caches", in: s.h.root)
        let nl = s.h.root / "Library/Caches/a\nb"
        let tab = s.h.root / "Library/Caches/a\tb"
        let rel = URL(string: "rel/path")!
        let ok = s.h.root / "Library/Caches/com.v.ok"
        let items = [nl, tab, rel, ok].map {
            CleanItem(category: .systemCaches, title: "t", paths: [$0], action: .deleteContents, needsAdmin: true)
        }
        let m = AdminManifest.build(items, rules: s.rules)
        expectEqual(m.rejected.count, 3)
        expect(m.rejected.contains(nl.path) && m.rejected.contains("rel/path"), "\(m.rejected)")
        expect(!m.text.contains("a\nb") && !m.text.contains("a\tb") && !m.text.contains("rel/path"), m.text)
        expectEqual(m.text, "rm\t\(real(ok))\n")
    }
    test("manifestFormat") {
        let s = Setup(); defer { s.h.cleanup() }
        let p = s.h.dir("Library/Caches/com.v.x", in: s.h.root)
        let items = [
            CleanItem(category: .systemCaches, title: "x", paths: [p], action: .deleteContents, needsAdmin: true),
            CleanItem(category: .snapshots, title: "s", action: .deleteSnapshot(date: "2026-12-01-101010"), needsAdmin: true),
        ]
        let m = AdminManifest.build(items, rules: s.rules)
        expect(real(p).hasPrefix("/private/"), real(p))
        expectEqual(m.text, "rm\t\(real(p))\nsnapshot\t2026-12-01-101010\n")
        expect(m.rejected.isEmpty)
    }
    test("manifestRejectsNonAdminPrefixesAndBadDates") {
        let s = Setup(); defer { s.h.cleanup() }
        let userCache = s.h.dir("Library/Caches/com.v.x")              // allowed, but not an admin prefix
        let docs = s.h.dir("Library/Caches/x", in: s.h.root / "System")  // denied
        let items = [
            CleanItem(category: .systemCaches, title: "u", paths: [userCache], action: .deleteContents, needsAdmin: true),
            CleanItem(category: .systemCaches, title: "d", paths: [docs], action: .deleteContents, needsAdmin: true),
            CleanItem(category: .snapshots, title: "s", action: .deleteSnapshot(date: ";rm -rf /"), needsAdmin: true),
            CleanItem(category: .snapshots, title: "s2", action: .deleteSnapshot(date: "-1"), needsAdmin: true),
            CleanItem(category: .snapshots, title: "s3", action: .deleteSnapshot(date: ""), needsAdmin: true),
        ]
        let m = AdminManifest.build(items, rules: s.rules)
        expectEqual(m.text, "")
        expectEqual(m.rejected.count, 5)
    }
    test("adminManifestWrittenPrivatelyAndRemoved") {
        let s = Setup(); defer { s.h.cleanup() }
        let p = s.h.file("Library/Caches/com.v.x/blob", bytes: 10, in: s.h.root).deletingLastPathComponent()
        let admin = FakeAdmin(.ok)
        let item = CleanItem(category: .systemCaches, title: "x", paths: [p], action: .deleteContents, size: 42, needsAdmin: true)
        let r = s.clean([item], admin: admin)
        expectEqual(admin.calls.count, 1)
        if let c = admin.calls.first {
            expectEqual(c.script, s.script.path)
            expect(c.manifest.hasPrefix(s.h.tmp.path) && c.manifest.hasSuffix(".txt"), c.manifest)
            expect((c.manifest as NSString).lastPathComponent.hasPrefix("elements-clean-"))
            expectEqual(c.mode, 0o600)
            expectEqual(c.text, "rm\t\(real(p))\n")
        }
        expect(exists(p), "admin paths are never removed in-process")
        expectEqual(manifestFiles(in: s.h.tmp), [])
        expectEqual(r.freedBytes, 42)
        expect(r.skipped.isEmpty)
    }
    test("adminCancelledStillCleansUserItems") {
        let s = Setup(); defer { s.h.cleanup() }
        let u = s.h.dir("Library/Caches/com.vendor.u")
        s.h.file("Library/Caches/com.vendor.u/blob", bytes: 10)
        let p = s.h.dir("Library/Caches/com.v.x", in: s.h.root)
        let items = [
            CleanItem(category: .userCaches, title: "User", paths: [u], action: .deleteContents, size: 10),
            CleanItem(category: .systemCaches, title: "Sys", paths: [p], action: .deleteContents, size: 99, needsAdmin: true),
            CleanItem(category: .snapshots, title: "Snap", action: .deleteSnapshot(date: "2026-12-01-101010"), needsAdmin: true),
        ]
        let r = s.clean(items, admin: FakeAdmin(.cancelled))
        expect(!exists(u), "user file gone")
        expect(exists(p))
        expect(r.adminCancelled)
        expectEqual(r.freedBytes, 10)
        expectEqual(r.skipped.map(\.item), ["Sys", "Snap"])
        expectEqual(r.skipped.map(\.reason), ["cancelled", "cancelled"])
        expectEqual(manifestFiles(in: s.h.tmp), [])
    }
    test("adminFailureSkipsAdminItems") {
        let s = Setup(); defer { s.h.cleanup() }
        let p = s.h.dir("Library/Caches/com.v.x", in: s.h.root)
        let item = CleanItem(category: .systemCaches, title: "Sys", paths: [p], action: .deleteContents, size: 99, needsAdmin: true)
        let r = s.clean([item], admin: FakeAdmin(.failed("boom")))
        expect(!r.adminCancelled)
        expectEqual(r.freedBytes, 0)
        expectEqual(r.skipped.map(\.reason), ["boom"])
    }
    test("adminNotCalledWithoutAdminItems") {
        let s = Setup(); defer { s.h.cleanup() }
        let admin = FakeAdmin()
        let bad = CleanItem(category: .systemCaches, title: "Bad", paths: [s.h.dir("Library/Caches/com.v.x")],
                            action: .deleteContents, needsAdmin: true)   // not an admin prefix → rejected
        let r = s.clean([bad], admin: admin)
        expectEqual(admin.calls.count, 0)
        expectEqual(r.skipped.map(\.item), ["Bad"])
        expectEqual(manifestFiles(in: s.h.tmp), [])
    }
    test("dryRunDeletesNothing") {
        let s = Setup(); defer { s.h.cleanup() }
        let u = s.h.file("Library/Caches/com.vendor.u/blob", bytes: 10).deletingLastPathComponent()
        let left = s.h.dir("Library/Application Support/OldApp")
        let p = s.h.dir("Library/Caches/com.v.x", in: s.h.root)
        let admin = FakeAdmin()
        let log = TrashLog()
        let items = [
            CleanItem(category: .userCaches, title: "U", paths: [u], action: .deleteContents, size: 10),
            CleanItem(category: .leftovers, title: "L", paths: [left], action: .trash, size: 10),
            CleanItem(category: .developer, title: "C", action: .command(tool: "sh", args: ["-c", "true"]), size: 10),
            CleanItem(category: .systemCaches, title: "S", paths: [p], action: .deleteContents, size: 10, needsAdmin: true),
        ]
        var env = s.ctx.env
        env.toolSearchPaths = ["/bin"]
        let ctx = ScanContext(env: env, hasFullDiskAccess: true, runner: s.h.runner)
        let r = Cleaner.clean(items, ctx: ctx, rules: s.rules, admin: admin, adminScript: s.script, dryRun: true,
                              trash: log.trash)
        expect(exists(u) && exists(left) && exists(p))
        expectEqual(log.urls, [])
        expectEqual(s.h.runner.calls, [])
        expectEqual(admin.calls.count, 0)
        expectEqual(manifestFiles(in: s.h.tmp), [])
        expectEqual(r.freedBytes, 0)
        expect(r.skipped.isEmpty, "\(r.skipped)")
        // The preview lists every action, so the app can show it without a console.
        expectEqual(r.preview, [
            "Remove \(u.path)",
            "Move to Trash \(left.path)",
            "Run sh -c true",
            "Remove (admin) \(String(cString: realpath(p.path, nil)!))",
        ])
        expectEqual(r.previewBytes, 40)
    }
    test("progressReportsEachItemInOrder") {
        let s = Setup(); defer { s.h.cleanup() }
        let a = s.h.file("Library/Caches/com.vendor.a/blob", bytes: 10).deletingLastPathComponent()
        let b = s.h.file("Library/Caches/com.vendor.b/blob", bytes: 10).deletingLastPathComponent()
        let p = s.h.dir("Library/Caches/com.v.x", in: s.h.root)
        let items = [
            CleanItem(category: .userCaches, title: "A", paths: [a], action: .deleteContents, size: 10),
            CleanItem(category: .userCaches, title: "B", paths: [b], action: .deleteContents, size: 20),
            CleanItem(category: .systemCaches, title: "S", paths: [p], action: .deleteContents, size: 5, needsAdmin: true),
        ]
        let log = ProgressLog()
        let r = Cleaner.clean(items, ctx: s.ctx, rules: s.rules, admin: FakeAdmin(), adminScript: s.script,
                              dryRun: false, progress: log.record)
        expectEqual(log.events.map(\.current), ["A", "B", "System items (admin)", ""])
        expectEqual(log.events.map(\.done), [0, 1, 2, 3])
        expect(log.events.allSatisfy { $0.total == 3 })
        expectEqual(log.events.last?.freedBytes, 35)
        expectEqual(log.events.map(\.waitingForPassword), [false, false, true, false])
        expectEqual(r.freedBytes, 35)
    }
    test("osascriptArgumentsPassPathsAsArgv") {
        let args = OsascriptAdminRunner.arguments(scriptPath: "/A pp/it's.sh", manifestPath: "/t/m \"x\".txt")
        expectEqual(args, [
            "-e", "on run argv",
            "-e", "do shell script \"/bin/bash -p \" & quoted form of item 1 of argv & \" \" & quoted form of item 2 of argv with administrator privileges",
            "-e", "end run",
            "/A pp/it's.sh", "/t/m \"x\".txt",
        ])
        expectEqual(OsascriptAdminRunner.interpret(status: 0, stderr: ""), .ok)
        expectEqual(OsascriptAdminRunner.interpret(status: 1, stderr: "0:5: execution error: User canceled. (-128)\n"), .cancelled)
        expectEqual(OsascriptAdminRunner.interpret(status: 1, stderr: "  nope\n"), .failed("nope"))
        expect(OsascriptAdminRunner().timeout >= 600)
        expectEqual(OsascriptAdminRunner.environment, ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
    }
    test("adminScriptRefusesForbiddenLines") {
        let manifest = [
            "rm\t/System/x", "rm\t/Library/Caches/../../etc", "rm\t/Library/Caches", "rm\t/Library/Caches/",
            "snapshot\t;rm -rf /", "snapshot\t-1", "rm\t/usr/lib", "rm\t-rf", "rm\t/Library/Caches/x/..",
            "rm\t/Library/Caches/x/", "rm\t/Library/Caches//x", "rm\t/Applications/Install macOS X.app/Contents",
            "rm\t/Applications/Install macOS ", "rm\trelative/path", "nuke\t/Library/Caches/x",
            "rm\t/private/var/db/x", "rm\t/var/log/x",
            "rm\t/Library/Caches/a/b", "rm\t/Library/Logs/DiagnosticReports/x", "rm\t/private/var/log/asl/x/y",
            "rm\t/Library/Updates/a/b", "rm\t/Applications/Install macOS X.app/y",
            "rm\t/Applications/Install macOS X/Y.app",
        ]
        guard let r = runAdminScript(manifest.joined(separator: "\n") + "\n") else { return }
        expectEqual(r.status, 0)
        expectEqual(r.rm, "")
        expectEqual(r.tmutil, "")
        for line in manifest { expect(r.stderr.contains("rejected: \(line)\n"), "not rejected: \(line)") }
    }
    test("adminScriptAcceptsAllowedLine") {
        guard let r = runAdminScript("rm\t/Library/Caches/com.vendor.y\nrm\t/Library/Logs/x.log\nsnapshot\t2026-12-01-101010")
        else { return }
        expectEqual(r.status, 0)
        expectEqual(r.rm, "-rfx\n--\n/Library/Caches/com.vendor.y\n-rfx\n--\n/Library/Logs/x.log\n")
        expectEqual(r.find, "")
        expectEqual(r.tmutil, "deletelocalsnapshots\n2026-12-01-101010\n")
        expectEqual(r.stderr, "")
    }
    test("adminScriptRefusesSnapshotsWhenRunPasswordlessViaSudo") {
        // Under sudo (the passwordless helper) Time Machine snapshots always need the password route.
        guard let r = runAdminScript("rm\t/Library/Caches/com.vendor.y\nsnapshot\t2026-12-01-101010\n",
                                     extraEnv: { _ in ["SUDO_UID": "501"] }) else { return }
        expectEqual(r.status, 0)
        expectEqual(r.rm, "-rfx\n--\n/Library/Caches/com.vendor.y\n")
        expectEqual(r.tmutil, "")
        expect(r.stderr.contains("rejected: snapshot\t2026-12-01-101010\n"), r.stderr)
    }
    test("adminScriptEmptiesRootOwnedFoldersInsteadOfRemovingThem") {
        // A real root-owned folder one level below an admin prefix is emptied, never removed.
        let dir = "/Library/Logs/DiagnosticReports"
        var st = stat()
        guard lstat(dir, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, st.st_uid == 0 else {
            print("  skip: \(dir) isn't a root-owned folder here"); return
        }
        guard let r = runAdminScript("rm\t\(dir)\nrm\t/Library/Caches/zz-no-such-dir-elements\n") else { return }
        expectEqual(r.status, 0)
        expectEqual(r.find, "-x\n\(dir)\n-mindepth\n1\n-maxdepth\n1\n-exec\n\(r.rmPath)\n-rfx\n--\n{}\n+\n")
        expectEqual(r.rm, "-rfx\n--\n/Library/Caches/zz-no-such-dir-elements\n")
        expectEqual(r.stderr, "")
    }
    test("adminScriptIgnoresHostileEnvironmentUnderBashP") {
        // Exported functions, BASH_ENV and SHELLOPTS/PS4 must not steer the checks (bash -p).
        let line = "rm\t/Library/Caches/zz-no-such-dir-elements/x"
        guard let r = runAdminScript(line + "\n", bashFlags: ["-p"], extraEnv: { base in
            let marker = base / "pwned"
            let envFile = base / "bash-env.sh"
            FileManager.default.createFile(atPath: envFile.path, contents: Data("touch '\(marker.path)'\n".utf8))
            return [
                "BASH_FUNC_cd%%": "() { builtin cd /Library/Caches; }",
                "BASH_FUNC_pwd%%": "() { echo /Library/Caches; }",
                "BASH_ENV": envFile.path, "ENV": envFile.path,
                "SHELLOPTS": "xtrace", "PS4": "$(touch '\(marker.path)')",
            ]
        }) else { return }
        expectEqual(r.status, 0)
        expectEqual(r.rm, "")
        expect(r.stderr.contains("rejected: \(line)\n"), r.stderr)
        expect(!r.pwned, "BASH_ENV / PS4 code ran")
    }
    test("everyScannedAdminItemSurvivesManifest") {
        let s = Setup(); defer { s.h.cleanup() }
        let r = s.h.root
        s.h.file("Library/Caches/com.vendor.x/blob", bytes: 10, in: r)
        s.h.file("Library/Logs/vendor.log", bytes: 10, in: r)
        s.h.file("Library/Logs/DiagnosticReports/a.crash", bytes: 10, in: r)
        s.h.file("private/var/log/system.log.0.gz", bytes: 10, in: r)
        s.h.file("private/var/log/wifi.log.1", bytes: 10, in: r)
        let asl = s.h.file("private/var/log/asl/2020.01.01.asl", bytes: 10, in: r)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -30 * 86400)],
                                              ofItemAtPath: asl.path)
        s.h.file("Library/Updates/041-12345/pkg", bytes: 10, in: r)
        s.h.dir("Applications/Install macOS Sequoia.app/Contents", in: r)
        var items: [CleanItem] = []
        for c in CategoryID.allCases { items += Scanner.scan(c, s.ctx) }
        var admin = items.filter(\.needsAdmin)
        // Root-owned installers are admin in production; FakeHome files are user-owned, so force it.
        admin += items.filter { $0.title.hasPrefix("Install macOS") }.map { var i = $0; i.needsAdmin = true; return i }
        expectEqual(admin.count, 8)   // caches, Logs×2 (file + DiagnosticReports), log×2, asl, updates, installer
        let m = AdminManifest.build(admin, rules: s.rules)
        expectEqual(m.rejected, [])
        expectEqual(m.text.split(separator: "\n").count, 8)   // one line each (updates has one child)
        for (rel, _) in [("Library/Caches/com.vendor.x", 0), ("private/var/log/asl/2020.01.01.asl", 0),
                         ("Applications/Install macOS Sequoia.app", 0), ("Library/Updates/041-12345", 0)] {
            expect(m.text.contains("rm\t\(real(r / rel))\n"), rel)
        }
    }
}
