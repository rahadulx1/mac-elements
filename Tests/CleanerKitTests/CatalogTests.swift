import Foundation
import CleanerKit

func catalogTests() {
    // MARK: User caches

    test("userCachesOnePerChild") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/com.foo/a", bytes: 10)
        h.file("Library/Caches/org.bar/b", bytes: 10)
        let items = Catalog.items(.userCaches, ctx(h))
        expectEqual(pathSet(items), [p(h.home/"Library/Caches/com.foo"), p(h.home/"Library/Caches/org.bar")])
        expect(items.allSatisfy { $0.paths.count == 1 && $0.action == .deleteContents && !$0.needsAdmin })
        expect(items.allSatisfy { $0.size == nil })
        expectEqual(Set(items.map(\.title)), ["com.foo", "org.bar"])
    }
    test("appleCachesSkippedExceptAllowlist") {
        let h = FakeHome(); defer { h.cleanup() }
        for n in ["com.apple.bird", "com.apple.Music", "CloudKit", "FamilyCircle", "com.apple.iWork.Pages",
                  "com.apple.Safari", "com.apple.dt.Xcode"] {
            h.file("Library/Caches/\(n)/x", bytes: 10)
        }
        h.file("Library/Caches/com.apple.appstore/Cache.db", bytes: 10)
        h.file("Library/Caches/com.apple.appstore/Cache.db-wal", bytes: 10)
        h.file("Library/Caches/com.apple.appstore/fsCachedData/x", bytes: 10)
        h.file("Library/Caches/com.apple.appstore/other.plist", bytes: 10)
        let got = pathSet(Catalog.items(.userCaches, ctx(h)))
        let c = h.home/"Library/Caches"
        expectEqual(got, [p(c/"com.apple.Music"), p(c/"com.apple.iWork.Pages"),
                          p(c/"com.apple.appstore/Cache.db"), p(c/"com.apple.appstore/Cache.db-wal"),
                          p(c/"com.apple.appstore/fsCachedData")])
        expect(pathSet(Catalog.items(.browsers, ctx(h))).contains(p(c/"com.apple.Safari/x")))
        expect(pathSet(Catalog.items(.developer, ctx(h))).contains(p(c/"com.apple.dt.Xcode/x")))
    }
    test("ownCacheSkipped") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/com.local.elements/x", bytes: 10)
        h.file("Library/Caches/com.foo/x", bytes: 10)
        let got = pathSet(Catalog.items(.userCaches, ctx(h)))
        expectEqual(got, [p(h.home/"Library/Caches/com.foo")])
    }
    test("developerClaimsHomebrewCache") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/Homebrew/downloads/x.tar.gz", bytes: 10)
        h.file("Library/Caches/pip/http/x", bytes: 10)
        let user = pathSet(Catalog.items(.userCaches, ctx(h)))
        expect(!user.contains { $0.contains("/Homebrew") || $0.contains("/pip") }, "\(user)")
        let dev = pathSet(Catalog.items(.developer, ctx(h)))
        expect(dev.contains(p(h.home/"Library/Caches/Homebrew/downloads")), "\(dev)")
        expect(dev.contains(p(h.home/"Library/Caches/pip/http")), "\(dev)")
    }
    test("electronCachesFound") {
        let h = FakeHome(); defer { h.cleanup() }
        let s = h.home/"Library/Application Support"
        h.file("Library/Application Support/Slack/Cache/data_0", bytes: 10)
        h.file("Library/Application Support/Slack/storage/keep", bytes: 10)
        h.file("Library/Application Support/Code/Default/GPUCache/data_0", bytes: 10)
        h.file("Library/Application Support/Slack/logs/x.log", bytes: 10)   // generic apps: no "logs"
        let user = Catalog.items(.userCaches, ctx(h))
        let dev = Catalog.items(.developer, ctx(h))
        let all = pathSet(user + dev)
        expect(all.contains(p(s/"Slack/Cache")), "\(all)")
        expect(all.contains(p(s/"Code/Default/GPUCache")), "\(all)")
        expectEqual(all.filter { $0.contains("/Application Support/") }.count, 2)
        expect(!all.contains { $0.contains("storage") || $0.contains("Slack/logs") })
        expectEqual(user.first { $0.paths.first.map(p) == p(s/"Slack/Cache") }?.title, "Slack — Cache")
    }
    test("tmpOnlyOlderThanThreeDays") {
        let h = FakeHome(); defer { h.cleanup() }
        let now = Date()
        let old = h.file("old", bytes: 10, in: h.tmp)
        h.file("new", bytes: 10, in: h.tmp)
        setMTime(old, now.addingTimeInterval(-4 * 86400))
        let got = pathSet(Catalog.items(.userCaches, ctx(h, now: now)))
        expect(got.contains(p(h.tmp/"old")), "\(got)")
        expect(!got.contains(p(h.tmp/"new")))
        expect(!got.contains(p(h.tmp)))
    }
    test("tmpSkipsDotAppleAndRunningProcessNames") {
        let h = FakeHome(); defer { h.cleanup() }
        let now = Date(), old = now.addingTimeInterval(-10 * 86400)
        for n in [".X11-unix-ish", "com.apple.launchd.abc", "Com.Apple.foo", "node", "keep-me"] {
            setMTime(h.file("\(n)/x", bytes: 10, in: h.tmp), old)
            setMTime(h.tmp/n, old)
        }
        let c = ScanContext(env: h.env, hasFullDiskAccess: true, running: RunningSet(processNames: ["Node"]),
                            runner: h.runner, now: now)
        let got = pathSet(Catalog.items(.userCaches, c)).filter { $0.hasPrefix(p(h.tmp)) }
        expectEqual(got, [p(h.tmp/"keep-me")])
    }
    test("tmpSkipsSocketsAndFifos") {
        // Short temp dir: a socket path must fit in sun_path (104 bytes).
        let short = URL(fileURLWithPath: "/private/tmp/ck-\(getpid())")
        try? FileManager.default.createDirectory(at: short, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: short) }
        let h = FakeHome(); defer { h.cleanup() }
        var env = h.env; env.tmp = short
        let now = Date(), old = now.addingTimeInterval(-10 * 86400)
        expectEqual(mkfifo((short/"fifo").path, 0o600), 0)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        let sockPath = (short/"sock").path
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in sockPath.utf8.enumerated() where i < buf.count - 1 { buf[i] = b }
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        expectEqual(bound, 0)
        FileManager.default.createFile(atPath: (short/"plain").path, contents: Data(count: 10))
        for n in ["fifo", "sock", "plain"] { setMTime(short/n, old) }
        let c = ScanContext(env: env, hasFullDiskAccess: true, runner: h.runner, now: now)
        let got = pathSet(Catalog.items(.userCaches, c)).filter { $0.hasPrefix(p(short)) }
        expectEqual(got, [p(short/"plain")])
    }
    test("tmpDirAgedByNewestEntryInside") {
        let h = FakeHome(); defer { h.cleanup() }
        let now = Date(), old = now.addingTimeInterval(-10 * 86400)
        // live/: old folder, but a file deep inside changed just now.
        let deep = h.file("live/a/b/c/new.txt", bytes: 10, in: h.tmp)
        for rel in ["live/a/b/c", "live/a/b", "live/a", "live"] { setMTime(h.tmp/rel, old) }
        _ = deep
        // stale/: everything old.
        let f = h.file("stale/a/b/old.txt", bytes: 10, in: h.tmp)
        setMTime(f, old)
        for rel in ["stale/a/b", "stale/a", "stale"] { setMTime(h.tmp/rel, old) }
        // A link inside pointing at something fresh isn't followed.
        h.symlink("stale2/link", to: h.tmp/"live/a/b/c", in: h.tmp)
        setMTimeNoFollow(h.tmp/"stale2/link", old)
        setMTime(h.tmp/"stale2", old)
        let got = pathSet(Catalog.items(.userCaches, ctx(h, now: now))).filter { $0.hasPrefix(p(h.tmp)) }
        expectEqual(got, [p(h.tmp/"stale"), p(h.tmp/"stale2")])
    }
    test("tmpFileKeptWhileCompanionFilesAreFresh") {
        let h = FakeHome(); defer { h.cleanup() }
        let now = Date(), old = now.addingTimeInterval(-10 * 86400)
        setMTime(h.file("x.db", bytes: 10, in: h.tmp), old)
        h.file("x.db-wal", bytes: 10, in: h.tmp)                  // fresh
        setMTime(h.file("y.db", bytes: 10, in: h.tmp), old)
        setMTime(h.file("y.db-shm", bytes: 10, in: h.tmp), old)
        h.file("z.db", bytes: 10, in: h.tmp)                      // fresh database…
        setMTime(h.file("z.db-wal", bytes: 10, in: h.tmp), old)   // …keeps its old WAL
        let got = pathSet(Catalog.items(.userCaches, ctx(h, now: now))).filter { $0.hasPrefix(p(h.tmp)) }
        expectEqual(got, [p(h.tmp/"y.db"), p(h.tmp/"y.db-shm")])
    }
    test("savedStateOnlySavedState") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Saved Application State/com.foo.savedState/x", bytes: 10)
        h.file("Library/Saved Application State/notes.txt", bytes: 10)
        let got = pathSet(Catalog.items(.userCaches, ctx(h)))
        expectEqual(got, [p(h.home/"Library/Saved Application State/com.foo.savedState")])
    }

    // MARK: Logs

    test("logsIncludeDiagnosticReports") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Logs/DiagnosticReports/a.ips", bytes: 10)
        h.file("Library/Logs/com.foo/x.log", bytes: 10)
        h.file("Library/Application Support/CrashReporter/x.plist", bytes: 10)
        let got = pathSet(Catalog.items(.logs, ctx(h)))
        expectEqual(got, [p(h.home/"Library/Logs/DiagnosticReports"), p(h.home/"Library/Logs/com.foo"),
                          p(h.home/"Library/Application Support/CrashReporter/x.plist")])
    }

    // MARK: Browsers

    test("browserCachesNotProfiles") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Google/Chrome/Default/Cache/data_0", bytes: 10)
        h.file("Library/Application Support/Google/Chrome/Default/History", bytes: 10)
        h.file("Library/Application Support/Google/Chrome/Default/Cookies", bytes: 10)
        h.file("Library/Caches/Google/Chrome/x", bytes: 10)
        let got = pathSet(Catalog.items(.browsers, ctx(h)))
        expect(got.contains(p(h.home/"Library/Application Support/Google/Chrome/Default/Cache")), "\(got)")
        expect(got.contains(p(h.home/"Library/Caches/Google/Chrome")), "\(got)")
        expect(!got.contains { $0.hasSuffix("History") || $0.hasSuffix("Cookies") || $0.hasSuffix("/Default") })
    }
    test("chromiumProfileCacheInBrowsers") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Google/Chrome/Profile 1/Code Cache/js/x", bytes: 10)
        h.file("Library/Application Support/BraveSoftware/Brave-Browser/Default/Service Worker/CacheStorage/x", bytes: 10)
        h.file("Library/Application Support/BraveSoftware/Brave-Browser/Default/Service Worker/Database/x", bytes: 10)
        let s = h.home/"Library/Application Support"
        let got = pathSet(Catalog.items(.browsers, ctx(h)))
        expectEqual(got, [p(s/"Google/Chrome/Profile 1/Code Cache"),
                          p(s/"BraveSoftware/Brave-Browser/Default/Service Worker/CacheStorage")])
        let user = pathSet(Catalog.items(.userCaches, ctx(h)))
        expect(!user.contains { $0.contains("/Application Support/") }, "\(user)")
    }
    test("firefoxCache2PerProfile") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/Firefox/Profiles/abc.default/cache2/entries/x", bytes: 10)
        h.file("Library/Caches/Firefox/Profiles/def.work/cache2/entries/y", bytes: 10)
        h.file("Library/Caches/Firefox/Profiles/def.work/startupCache/z", bytes: 10)
        let items = Catalog.items(.browsers, ctx(h))
        let f = h.home/"Library/Caches/Firefox/Profiles"
        expectEqual(pathSet(items), [p(f/"abc.default/cache2"), p(f/"def.work/cache2")])
        expect(items.contains { $0.title == "Firefox — abc.default" })
        expect(!pathSet(Catalog.items(.userCaches, ctx(h))).contains { $0.contains("Firefox") })
    }

    // MARK: Developer

    test("vscodeCacheInDeveloper") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Code/CachedData/x", bytes: 10)
        h.file("Library/Application Support/Cursor/logs/x.log", bytes: 10)
        h.file("Library/Application Support/Code/User/settings.json", bytes: 10)
        let s = h.home/"Library/Application Support"
        let dev = pathSet(Catalog.items(.developer, ctx(h)))
        expectEqual(dev, [p(s/"Code/CachedData"), p(s/"Cursor/logs")])
        expect(!pathSet(Catalog.items(.userCaches, ctx(h))).contains { $0.contains("Application Support") })
    }
    test("developerRoots") {
        let h = FakeHome(); defer { h.cleanup() }
        for rel in ["Library/Developer/Xcode/DerivedData/App-abc/x", "Library/Developer/Xcode/iOS DeviceSupport/17.0/x",
                    "Library/Developer/CoreSimulator/Caches/dyld/x", ".npm/_cacache/index-v5/x",
                    ".cargo/registry/cache/idx/x", ".gradle/caches/8.0/x", ".bun/install/cache/x",
                    ".composer/cache/files/x", "Library/Caches/JetBrains/IntelliJ/x"] {
            h.file(rel, bytes: 10)
        }
        let dev = pathSet(Catalog.items(.developer, ctx(h)))
        for rel in ["Library/Developer/Xcode/DerivedData/App-abc", "Library/Developer/Xcode/iOS DeviceSupport/17.0",
                    "Library/Developer/CoreSimulator/Caches/dyld", ".npm/_cacache/index-v5",
                    ".cargo/registry/cache/idx", ".gradle/caches/8.0", ".bun/install/cache/x",
                    ".composer/cache/files", "Library/Caches/JetBrains/IntelliJ"] {
            expect(dev.contains(p(h.home/rel)), "missing \(rel)")
        }
        expectEqual(dev.count, 9)
    }
    test("defaultsUncheckedWhereSpecSays") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Developer/Xcode/Archives/2026-01-01/x.xcarchive/x", bytes: 10)
        h.file(".m2/repository/org/x.jar", bytes: 10)
        h.file("Library/Developer/Xcode/DerivedData/App/x", bytes: 10)
        let items = Catalog.items(.developer, ctx(h))
        let archive = items.first { $0.paths.first.map(p) == p(h.home/"Library/Developer/Xcode/Archives/2026-01-01") }
        let maven = items.first { $0.paths.first.map(p) == p(h.home/".m2/repository/org") }
        let derived = items.first { $0.paths.first.map(p) == p(h.home/"Library/Developer/Xcode/DerivedData/App") }
        expectEqual(archive?.defaultSelected, false)
        expectEqual(maven?.defaultSelected, false)
        expectEqual(derived?.defaultSelected, true)
    }

    // MARK: Mail

    test("mailOnlyMailDownloads") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/abc/a.pdf", bytes: 10)
        h.file("Library/Mail/V10/MailData/Envelope Index", bytes: 10)
        h.file("Library/Messages/Caches/x", bytes: 10)
        h.file("Library/Messages/Attachments/a.jpg", bytes: 10)
        let got = pathSet(Catalog.items(.mail, ctx(h)))
        expectEqual(got, [p(h.home/"Library/Containers/com.apple.mail/Data/Library/Mail Downloads/abc"),
                          p(h.home/"Library/Messages/Caches/x")])
        let all = pathSet(CategoryID.allCases.flatMap { Catalog.items($0, ctx(h)) })
        expect(!all.contains { $0.contains("/Library/Mail/") || $0.contains("Attachments") }, "\(all)")
    }

    // MARK: Full Disk Access

    test("containersNeedFullDiskAccess") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Containers/com.foo.app/Data/Library/Caches/x/y", bytes: 10)
        h.file("Library/Group Containers/ABCDE12345.com.foo/Library/Caches/z", bytes: 10)
        h.file("Library/Containers/com.apple.Safari/Data/Library/Caches/s", bytes: 10)
        h.file("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/m", bytes: 10)
        h.file("Library/Caches/com.foo/x", bytes: 10)
        for cat in [CategoryID.userCaches, .browsers, .mail] {
            let items = Catalog.items(cat, ctx(h, fda: false))
            expect(!pathSet(items).contains { $0.contains("Containers") }, "\(cat)")
            let ph = items.filter { $0.disabledReason == "Needs Full Disk Access" }
            expectEqual(ph.count, 1)
            expectEqual(ph.first?.paths, [])
            expectEqual(ph.first?.id, "\(cat.rawValue):fda")
            expectEqual(ph.first?.defaultSelected, false)
        }
        expect(pathSet(Catalog.items(.userCaches, ctx(h, fda: false))).contains(p(h.home/"Library/Caches/com.foo")))
        // With access: the container items appear and there is no placeholder.
        let user = Catalog.items(.userCaches, ctx(h, fda: true))
        expect(pathSet(user).contains(p(h.home/"Library/Containers/com.foo.app/Data/Library/Caches/x")))
        expect(pathSet(user).contains(p(h.home/"Library/Group Containers/ABCDE12345.com.foo/Library/Caches/z")))
        expect(!pathSet(user).contains { $0.contains("com.apple.Safari") })
        expect(!user.contains { $0.disabledReason != nil })
        expect(pathSet(Catalog.items(.browsers, ctx(h, fda: true)))
            .contains(p(h.home/"Library/Containers/com.apple.Safari/Data/Library/Caches/s")))
    }
    test("fullDiskAccessProbe") {
        let h = FakeHome(); defer { h.cleanup() }
        let safari = h.dir("Library/Safari")
        expect(Scanner.fullDiskAccessGranted(home: h.home))
        chmod(safari.path, 0)
        defer { chmod(safari.path, 0o755) }
        expect(!Scanner.fullDiskAccessGranted(home: h.home))
    }

    // MARK: System (admin)

    test("systemCachesThirdPartyOnly") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/com.apple.x/a", bytes: 10, in: h.root)
        h.file("Library/Caches/com.vendor.y/a", bytes: 10, in: h.root)
        h.file("Library/Logs/DiagnosticReports/a.ips", bytes: 10, in: h.root)
        let items = Catalog.items(.systemCaches, ctx(h))
        expectEqual(pathSet(items), [p(h.root/"Library/Caches/com.vendor.y"), p(h.root/"Library/Logs/DiagnosticReports")])
        expect(!items.isEmpty && items.allSatisfy { $0.needsAdmin })
    }
    test("varLogOnlyRotated") {
        let h = FakeHome(); defer { h.cleanup() }
        let log = h.root/"private/var/log"
        for n in ["system.log", "system.log.0.gz", "wifi.log.1", "install.log.bz2", "fsck_apfs.log", "x.12"] {
            h.file(n, bytes: 10, in: log)
        }
        let oldAsl = h.file("asl/2026.01.01.asl", bytes: 10, in: log)
        h.file("asl/new.asl", bytes: 10, in: log)
        h.file("asl/old.txt", bytes: 10, in: log)
        setMTime(oldAsl, Date().addingTimeInterval(-8 * 86400))
        setMTime(log/"asl/old.txt", Date().addingTimeInterval(-8 * 86400))
        let items = Catalog.items(.systemCaches, ctx(h))
        expectEqual(pathSet(items), [p(log/"system.log.0.gz"), p(log/"wifi.log.1"), p(log/"install.log.bz2"),
                                     p(log/"x.12"), p(log/"asl/2026.01.01.asl")])
        expect(items.allSatisfy { $0.needsAdmin })
    }

    // MARK: Installers

    test("installMacOSAppUnchecked") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Applications/Install macOS Sonoma.app/Contents/Info.plist", bytes: 10, in: h.root)
        h.file("Applications/Safari.app/Contents/Info.plist", bytes: 10, in: h.root)
        let items = Catalog.items(.installers, ctx(h))
        expectEqual(pathSet(items), [p(h.root/"Applications/Install macOS Sonoma.app")])
        expectEqual(items.first?.defaultSelected, false)
        expectEqual(items.first?.needsAdmin, false)   // owned by the test user, not root
    }
    test("ipswFound") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/iTunes/iPhone Software Updates/iPhone_17.ipsw", bytes: 10)
        h.file("Library/iTunes/iPad Software Updates/notes.txt", bytes: 10)
        let items = Catalog.items(.installers, ctx(h))
        expectEqual(pathSet(items), [p(h.home/"Library/iTunes/iPhone Software Updates/iPhone_17.ipsw")])
        expectEqual(items.first?.defaultSelected, true)
    }
    test("oldDownloadsInstallersUnchecked") {
        let h = FakeHome(); defer { h.cleanup() }
        let old = h.file("Downloads/Old.dmg", bytes: 10)
        let oldPkg = h.file("Downloads/Thing.PKG", bytes: 10)
        h.file("Downloads/New.dmg", bytes: 10)
        let doc = h.file("Downloads/report.pdf", bytes: 10)
        for u in [old, oldPkg, doc] { setMTime(u, Date().addingTimeInterval(-31 * 86400)) }
        let items = Catalog.items(.installers, ctx(h))
        expectEqual(pathSet(items), [p(old), p(oldPkg)])
        expect(items.allSatisfy { !$0.defaultSelected })
    }

    // MARK: Trash, leftovers, snapshots

    test("trashContentsAndVolumes") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file(".Trash/a", bytes: 10)
        let uid = getuid()
        h.file("Ext/.Trashes/\(uid)/b", bytes: 10, in: h.volumes)
        h.file("Ext/.Trashes/\(uid + 1)/other", bytes: 10, in: h.volumes)
        h.symlink("Boot", to: h.root, in: h.volumes)
        h.file(".Trashes/\(uid)/boot", bytes: 10, in: h.root)
        let got = pathSet(Catalog.items(.trash, ctx(h)))
        expectEqual(got, [p(h.home/".Trash/a"), p(h.volumes/"Ext/.Trashes/\(uid)/b")])
    }
    test("snapshotsEmptyHere") {
        let h = FakeHome(); defer { h.cleanup() }
        expect(Catalog.items(.snapshots, ctx(h)).isEmpty)
    }

    // MARK: Safety

    test("unreadableRootIsSkipped") {
        let h = FakeHome(); defer { h.cleanup() }
        let d = h.dir("Library/Caches/com.foo")
        h.file("x", bytes: 10_000, in: d)
        chmod(d.path, 0)
        defer { chmod(d.path, 0o755) }
        let items = Scanner.scan(.userCaches, ctx(h))
        expectEqual(items.count, 1)
        expectEqual(items.first?.size, 0)
        // An unreadable category root yields nothing.
        let logs = h.dir("Library/Logs")
        h.file("y.log", bytes: 10, in: logs)
        chmod(logs.path, 0)
        defer { chmod(logs.path, 0o755) }
        expect(Scanner.scan(.logs, ctx(h)).isEmpty)
        // A missing root: nothing, no crash.
        expect(Scanner.scan(.developer, ctx(h)).isEmpty)
    }
    test("symlinkedRootIsSkipped") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Documents/secret.txt", bytes: 10)
        h.symlink("Library/Logs", to: h.home/"Documents")
        expect(Catalog.items(.logs, ctx(h)).isEmpty)
    }
    test("symlinkChildIsEmittedAsLink") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Documents/big", bytes: 200_000)
        let link = h.symlink("Library/Caches/doclink", to: h.home/"Documents")
        let items = Scanner.scan(.userCaches, ctx(h))
        expectEqual(pathSet(items), [p(link)])
        expect((items.first?.size ?? .max) < 100_000)
    }
    test("scanSizesAndSortsDescending") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/small/x", bytes: 5_000)
        h.file("Library/Caches/big/x", bytes: 500_000)
        h.file("Library/Caches/mid/x", bytes: 50_000)
        let items = Scanner.scan(.userCaches, ctx(h))
        expectEqual(items.map(\.title), ["big", "mid", "small"])
        expect((items.first?.size ?? 0) >= 500_000)
    }
    test("everyEmittedPathPassesRules") {
        let h = FakeHome(); defer { h.cleanup() }
        populateRich(h)
        let rules = PathRules(env: h.env)
        var total = 0
        for fda in [true, false] {
            for cat in CategoryID.allCases {
                for item in Scanner.scan(cat, ctx(h, fda: fda)) {
                    for u in item.paths {
                        total += 1
                        expect(rules.check(u), "\(cat): \(u.path)")
                    }
                    expectEqual(item.category, cat)
                }
            }
        }
        expect(total > 30, "only \(total) paths")
    }

    // MARK: RunningSet

    test("appleNamesSkippedInUserCaches") {
        let h = FakeHome(); defer { h.cleanup() }
        for n in ["Animoji", "AMSDataMigratorTool", "ColorSync", "SomeKit", "sometoold", "CoreThing", "com.foo"] {
            h.file("Library/Caches/\(n)/x", bytes: 10)
        }
        h.dir("System/Library/PrivateFrameworks/SomeKit.framework", in: h.root)
        h.file("usr/libexec/sometoold", bytes: 10, in: h.root)
        h.dir("System/Library/CoreServices/CoreThing.app", in: h.root)
        let got = pathSet(Catalog.items(.userCaches, ctx(h)))
        expectEqual(got, [p(h.home/"Library/Caches/com.foo")])
    }
    test("appleAppSupportFoldersSkippedForElectronCaches") {
        let h = FakeHome(); defer { h.cleanup() }
        let s = h.home/"Library/Application Support"
        for n in ["CloudDocs", "FileProvider", "Knowledge", "Animoji", "MyFwk", "com.appleish", "Slack"] {
            h.file("Library/Application Support/\(n)/Cache/x", bytes: 10)
        }
        h.dir("System/Library/Frameworks/MyFwk.framework", in: h.root)
        let got = pathSet(Catalog.items(.userCaches, ctx(h)))
        expectEqual(got.filter { $0.contains("/Application Support/") }, [p(s/"Slack/Cache")])
    }
    test("systemCachesSkipAppleNames") {
        let h = FakeHome(); defer { h.cleanup() }
        for n in ["ColorSync", "Desktop Pictures", "colorsync2", "com.applex", "com.vendor.y"] {
            h.file("Library/Caches/\(n)/a", bytes: 10, in: h.root)
        }
        h.dir("System/Library/PrivateFrameworks/colorsync2.framework", in: h.root)
        let items = Catalog.items(.systemCaches, ctx(h))
        expectEqual(pathSet(items), [p(h.root/"Library/Caches/com.vendor.y")])
    }
    test("runningSetMatches") {
        let r = RunningSet(bundleIDs: ["com.Foo.App"], processNames: ["brew"])
        expect(r.isRunning(.bundleID("com.foo.app")))
        expect(r.isRunning(.process("brew")))
        expect(!r.isRunning(.process("npm")))
        expect(!r.isRunning(nil))
    }
}

// MARK: - Helpers

private func ctx(_ h: FakeHome, fda: Bool = true, now: Date = Date()) -> ScanContext {
    ScanContext(env: h.env, hasFullDiskAccess: fda, running: RunningSet(), installedBundleIDs: nil,
                runner: h.runner, now: now)
}

private func p(_ u: URL) -> String { u.standardizedFileURL.path }

private func pathSet(_ items: [CleanItem]) -> Set<String> { Set(items.flatMap { $0.paths.map(p) }) }

private func setMTime(_ u: URL, _ d: Date) {
    try? FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: u.path)
}

/// Sets a symlink's own mtime (lutimes).
private func setMTimeNoFollow(_ u: URL, _ d: Date) {
    let t = d.timeIntervalSince1970
    var tv = [timeval(tv_sec: Int(t), tv_usec: 0), timeval(tv_sec: Int(t), tv_usec: 0)]
    _ = lutimes(u.path, &tv)
}

private func populateRich(_ h: FakeHome) {
    let homeFiles = [
        "Library/Caches/com.foo/x", "Library/Caches/com.apple.Music/x", "Library/Caches/com.apple.bird/x",
        "Library/Caches/Homebrew/downloads/x", "Library/Caches/Yarn/v6/x", "Library/Caches/com.apple.dt.Xcode/x",
        "Library/Caches/Google/Chrome/x", "Library/Caches/com.apple.Safari/x",
        "Library/Caches/Firefox/Profiles/a.default/cache2/x", "Library/Caches/com.apple.appstore/Cache.db",
        "Library/Containers/com.foo.app/Data/Library/Caches/x/y",
        "Library/Containers/com.apple.Safari/Data/Library/Caches/s",
        "Library/Containers/com.apple.mail/Data/Library/Mail Downloads/m",
        "Library/Group Containers/G.com.foo/Library/Caches/z",
        "Library/Saved Application State/com.foo.savedState/x",
        "Library/Logs/DiagnosticReports/a.ips", "Library/Application Support/CrashReporter/c",
        "Library/Application Support/Slack/Cache/x", "Library/Application Support/Slack/storage/x",
        "Library/Application Support/Code/Default/GPUCache/x", "Library/Application Support/Code/logs/x",
        "Library/Application Support/Google/Chrome/Default/Cache/x",
        "Library/Application Support/Google/Chrome/Default/History",
        "Library/Developer/Xcode/DerivedData/A/x", "Library/Developer/Xcode/Archives/A/x",
        "Library/Developer/Xcode/Products/A/x", "Library/Developer/CoreSimulator/Caches/A/x",
        ".npm/_cacache/x", ".cargo/registry/src/x/y", ".cargo/git/checkouts/x/y", ".gradle/caches/x/y",
        ".m2/repository/x/y", ".bun/install/cache/x", ".composer/cache/x/y",
        "Library/Messages/Caches/x", "Library/iTunes/iPhone Software Updates/a.ipsw",
        "Downloads/old.dmg", ".Trash/a", "Documents/secret", "Library/Preferences/com.foo.plist",
        "Library/Keychains/login.keychain-db",
    ]
    for f in homeFiles { h.file(f, bytes: 100) }
    let old = Date().addingTimeInterval(-40 * 86400)
    setMTime(h.home/"Downloads/old.dmg", old)
    h.symlink("Library/Caches/doclink", to: h.home/"Documents")
    h.symlink("Library/Caches/Homebrew/syslink", to: h.root/"System")
    setMTime(h.file("oldtmp", bytes: 10, in: h.tmp), old)
    for f in ["Library/Caches/com.vendor/x", "Library/Caches/com.apple.x/y", "Library/Logs/a/x",
              "private/var/log/system.log.0.gz", "private/var/log/system.log", "System/Library/x",
              "Applications/Install macOS Sonoma.app/Contents/x"] {
        h.file(f, bytes: 100, in: h.root)
    }
    setMTime(h.file("private/var/log/asl/a.asl", bytes: 10, in: h.root), old)
    h.file("Ext/.Trashes/\(getuid())/b", bytes: 10, in: h.volumes)
}
