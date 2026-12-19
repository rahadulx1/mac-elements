import Foundation
import CleanerKit

func leftoverTests() {
    // MARK: Matching

    test("normalizeStripsPrefixes") {
        expectEqual(normalizeBundleName("ABCDE12345.com.foo.app"), "com.foo.app")
        expectEqual(normalizeBundleName("group.com.foo.app"), "com.foo.app")
        expectEqual(normalizeBundleName("com.foo.app.plist"), "com.foo.app")
        expectEqual(normalizeBundleName("com.foo.app.savedState"), "com.foo.app")
        expectEqual(normalizeBundleName("com.foo.app.binarycookies"), "com.foo.app")
        expectEqual(normalizeBundleName("Slack"), nil)
        expectEqual(normalizeBundleName("com.foo"), nil)
        expectEqual(normalizeBundleName("com.foo.plist"), nil)
        expectEqual(normalizeBundleName("Google Chrome.app.x"), nil)
    }
    test("helperOfInstalledAppKept") {
        let m = LeftoverMatcher(installed: ["com.foo.app"])
        expect(!m.isLeftover("com.foo.app.helper"))
        expect(!m.isLeftover("group.com.foo.app"))
        expect(!m.isLeftover("com.Foo.App.plist"))
    }
    test("sameVendorKept") {
        expect(!LeftoverMatcher(installed: ["com.foo.app"]).isLeftover("com.foo.other"))
    }
    test("unrelatedIsLeftover") {
        let m = LeftoverMatcher(installed: ["com.foo.app"])
        expect(m.isLeftover("net.gone.tool"))
        expect(m.isLeftover("ABCDE12345.net.gone.tool"))
        expect(!m.isLeftover("Slack"))
    }
    test("appleNeverLeftover") {
        let m = LeftoverMatcher(installed: ["com.foo.app"])
        expect(!m.isLeftover("systemgroup.com.apple.icloud.searchpartyd.sharedsettings.plist"))
        expect(!m.isLeftover("systemgroup.com.apple.x.plist"))
        expect(!m.isLeftover("org.cups.PrintingPrefs.plist"))
        expect(!m.isLeftover("ABCDE12345.com.apple.notes"))
        expect(!m.isLeftover("net.vendor.com.apple.thing"))
        expect(!m.isLeftover("com.appleinternal.thing.x"))
        expect(!m.isLeftover("com.apple.whatever"))
        expect(!m.isLeftover("com.apple.whatever.plist"))
        expect(!m.isLeftover("group.com.apple.notes"))
    }

    // MARK: Catalog

    test("leftoversDisabledWithoutInstalledList") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/net.gone.tool/x", bytes: 10)
        let items = Catalog.items(.leftovers, lctx(h, installed: nil))
        expectEqual(items.count, 1)
        expectEqual(items.first?.paths, [])
        expectEqual(items.first?.disabledReason, "Can't list installed apps reliably")
        expectEqual(items.first?.defaultSelected, false)
        expect(Catalog.items(.snapshots, lctx(h, installed: nil)).isEmpty)
    }
    test("leftoverActionIsTrash") {
        let h = FakeHome(); defer { h.cleanup() }
        let l = h.home/"Library"
        for f in ["Application Support/net.gone.tool/x", "Application Support/com.foo.app.helper/x",
                  "Application Support/com.foo.other/x", "Application Support/Slack/x",
                  "Application Support/com.apple.foo/x", "Application Support/com.local.elements/x",
                  "Preferences/net.gone.tool.plist", "Preferences/net.gone.notplist.txt",
                  "Caches/net.gone.tool/x", "Saved Application State/net.gone.tool.savedState/x",
                  "Containers/net.gone.tool/Data/x", "HTTPStorages/net.gone.tool/x", "WebKit/net.gone.tool/x",
                  "Group Containers/group.net.gone.tool/x", "Logs/net.gone.tool/x"] {
            h.file("Library/" + f, bytes: 10)
        }
        let items = Scanner.scan(.leftovers, lctx(h, installed: ["com.foo.app"]))
        let got = Set(items.flatMap { $0.paths.map(\.path) })
        let want = Set(["Application Support/net.gone.tool", "Preferences/net.gone.tool.plist",
                        "Saved Application State/net.gone.tool.savedState",
                        "Containers/net.gone.tool", "HTTPStorages/net.gone.tool", "WebKit/net.gone.tool"]
            .map { (l/$0).path })
        expectEqual(got, want)
        let rules = PathRules(env: h.env)
        for item in items {
            expectEqual(item.action, .trash)
            expectEqual(item.defaultSelected, false)
            expectEqual(item.category, .leftovers)
            expectEqual(item.disabledReason, nil)
            expect(item.paths.count == 1 && rules.checkLeftover(item.paths[0]), "\(item.paths)")
            expectEqual(item.owner, .bundleID("net.gone.tool"))
        }
    }
    test("leftoverContainersNeedFullDiskAccess") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Containers/net.gone.tool/Data/x", bytes: 10)
        h.file("Library/WebKit/net.gone.tool/x", bytes: 10)
        let items = Catalog.items(.leftovers, lctx(h, installed: ["com.foo.app"], fda: false))
        expectEqual(items.flatMap { $0.paths.map(\.path) }, [(h.home/"Library/WebKit/net.gone.tool").path])
    }
    test("leftoverSkipsRunning") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/net.gone.tool/x", bytes: 10)
        h.file("Library/WebKit/net.gone.tool.helper/x", bytes: 10)
        h.file("Library/WebKit/org.other.thing/x", bytes: 10)
        let running = RunningSet(bundleIDs: ["NET.gone.tool"])
        let items = Catalog.items(.leftovers, lctx(h, installed: ["com.foo.app"], running: running))
        expectEqual(items.flatMap { $0.paths.map(\.path) }, [(h.home/"Library/WebKit/org.other.thing").path])
    }
    test("leftoverLaunchAgents") {
        let h = FakeHome(); defer { h.cleanup() }
        let program = h.file("bin/live-agent", bytes: 10)
        writePlist(h.home/"Library/LaunchAgents/net.dead.agent.plist",
                   ["Label": "net.dead.agent", "Program": (h.home/"bin/gone").path])
        writePlist(h.home/"Library/LaunchAgents/net.live.agent.plist",
                   ["Label": "net.live.agent", "ProgramArguments": [program.path, "--run"]])
        writePlist(h.home/"Library/LaunchAgents/net.noprog.agent.plist", ["Label": "net.noprog.agent"])
        writePlist(h.root/"Library/LaunchDaemons/org.daemon.svc.plist",
                   ["Label": "org.daemon.svc.main", "Program": program.path])
        h.file("Library/Application Support/net.live.agent/x", bytes: 10)
        h.file("Library/Application Support/net.dead.agent/x", bytes: 10)
        h.file("Library/Application Support/org.daemon.svc/x", bytes: 10)
        let items = Catalog.items(.leftovers, lctx(h, installed: ["com.foo.app"]))
        let l = h.home/"Library"
        expectEqual(Set(items.flatMap { $0.paths.map(\.path) }),
                    [(l/"LaunchAgents/net.dead.agent.plist").path, (l/"Application Support/net.dead.agent").path])
    }

    test("leftoverSkipsAnythingTouchedWithin30Days") {
        let h = FakeHome(); defer { h.cleanup() }
        let now = Date(), old = now.addingTimeInterval(-40 * 86400)
        let s = h.home/"Library/Application Support"
        // Old folder, but a file deep inside was written 10 days ago.
        setMTime(h.file("Library/Application Support/net.used.tool/a/b/token.json", bytes: 10),
                 now.addingTimeInterval(-10 * 86400))
        for rel in ["net.used.tool/a/b", "net.used.tool/a", "net.used.tool"] { setMTime(s/rel, old) }
        setMTime(h.file("Library/Application Support/net.stale.tool/a/x", bytes: 10), old)
        for rel in ["net.stale.tool/a", "net.stale.tool"] { setMTime(s/rel, old) }
        h.file("Library/Preferences/net.fresh.tool.plist", bytes: 10)   // written just now
        setMTime(h.file("Library/Preferences/net.stale.tool.plist", bytes: 10), old)
        let items = Catalog.items(.leftovers, lctx(h, installed: ["com.foo.app"], now: now))
        expectEqual(Set(items.flatMap { $0.paths.map(\.path) }),
                    [(s/"net.stale.tool").path, (h.home/"Library/Preferences/net.stale.tool.plist").path])
    }
    test("leftoverSkipsCLIToolVendors") {
        let h = FakeHome(); defer { h.cleanup() }
        let bin = h.dir("bin", in: h.base)
        for (n, mode) in [("vercel", 0o755), ("other", 0o644)] {
            FileManager.default.createFile(atPath: (bin/n).path, contents: Data("#!/bin/sh\n".utf8))
            chmod((bin/n).path, mode_t(mode))
        }
        var env = h.env
        env.toolSearchPaths = [bin.path]
        for n in ["com.vercel.cli", "com.Vercel.other", "com.other.cli", "net.gone.tool"] {
            h.file("Library/Application Support/\(n)/auth.json", bytes: 10)
        }
        let items = Catalog.items(.leftovers, lctx(h, installed: ["com.foo.app"], env: env))
        let s = h.home/"Library/Application Support"
        expectEqual(Set(items.flatMap { $0.paths.map(\.path) }), [(s/"com.other.cli").path, (s/"net.gone.tool").path])
    }
    test("leftoverNotDuplicatedInUserCaches") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/net.gone.tool/x", bytes: 10)
        h.file("Library/Application Support/net.gone.tool/x", bytes: 10)
        let ctx = lctx(h, installed: ["com.foo.app"])
        let caches = Set(Catalog.items(.userCaches, ctx).flatMap { $0.paths.map(\.path) })
        let left = Set(Catalog.items(.leftovers, ctx).flatMap { $0.paths.map(\.path) })
        expect(caches.contains((h.home/"Library/Caches/net.gone.tool").path), "\(caches)")
        expectEqual(left, [(h.home/"Library/Application Support/net.gone.tool").path])
        expect(caches.isDisjoint(with: left))
    }

    // MARK: Installed apps

    test("installedAppsCollect") {
        let h = FakeHome(); defer { h.cleanup() }
        let vol = h.base/"vol"
        var mdfindPaths: [String] = []
        var want: Set<String> = []
        for i in 0..<20 {
            let id = "com.spot.app\(i)"
            mdfindPaths.append(makeBundle(vol/"App\(i).app", id: id).path)
            want.insert(id)
        }
        let foo = makeBundle(h.root/"Applications/Foo.app", id: "com.foo.app")
        makeBundle(foo/"Contents/Library/LoginItems/FooHelper.app", id: "com.foo.helper")
        makeBundle(foo/"Contents/PlugIns/FooExt.appex", id: "com.foo.ext")
        makeBundle(foo/"Contents/Applications/FooTool.app", id: "com.foo.tool")
        makeBundle(foo/"Contents/PlugIns/Deep.appex/Contents/PlugIns/Deeper.appex", id: "com.foo.deeper")
        makeBundle(h.home/"Applications/Bar.app", id: "com.bar.app")
        makeBundle(h.root/"System/Applications/Notes.app", id: "com.apple.Notes")
        makeBundle(h.root/"System/Library/CoreServices/Finder.app", id: "com.apple.finder")
        makeBundle(h.root/"Applications/Setapp/Baz.app", id: "com.baz.app")
        h.dir("Applications/NotABundle", in: h.root)
        want.formUnion(["com.foo.app", "com.foo.helper", "com.foo.ext", "com.foo.tool", "com.bar.app",
                        "com.apple.Notes", "com.apple.finder", "com.baz.app"])
        h.runner.set("/usr/bin/mdfind kMDItemContentType == 'com.apple.application-bundle'",
                     stdout: mdfindPaths.joined(separator: "\n") + "\n/nonexistent/X.app\n")
        let got = InstalledApps.collect(env: h.env, runner: h.runner)
        expectEqual(got, want)
        expect(!(got ?? []).contains("com.foo.deeper"))
    }
    test("installedAppsReadsIOSWrapper") {
        let h = FakeHome(); defer { h.cleanup() }
        var paths: [String] = []
        for i in 0..<20 { paths.append(makeBundle(h.base/"vol/A\(i).app", id: "com.spot.a\(i)").path) }
        // Wrapper/<Y>.app only.
        let ios = h.dir("Applications/Game.app", in: h.root)
        makeBundle(ios/"Wrapper/GameiOS.app", id: "com.ios.game")
        // WrappedBundle symlink only (target outside Wrapper/).
        let ios2 = h.dir("vol/Chat.app", in: h.base)
        makeBundle(ios2/"Inner/ChatiOS.app", id: "com.ios.chat")
        try? FileManager.default.createSymbolicLink(atPath: (ios2/"WrappedBundle").path,
                                                    withDestinationPath: "Inner/ChatiOS.app")
        paths.append(ios2.path)
        h.runner.set("/usr/bin/mdfind kMDItemContentType == 'com.apple.application-bundle'",
                     stdout: paths.joined(separator: "\n"))
        let got = InstalledApps.collect(env: h.env, runner: h.runner) ?? []
        expect(got.contains("com.ios.game"), "\(got.sorted())")
        expect(got.contains("com.ios.chat"), "\(got.sorted())")
        // So its container is not a leftover.
        h.file("Library/Containers/com.ios.game/Data/x", bytes: 10)
        let items = Catalog.items(.leftovers, lctx(h, installed: got))
        expect(items.isEmpty, "\(items.map(\.title))")
    }
    test("installedAppsTooFewIsNil") {
        // Spotlight yields 5 ids; 40 apps on disk don't make up for it.
        let h = FakeHome(); defer { h.cleanup() }
        var paths: [String] = []
        for i in 0..<5 { paths.append(makeBundle(h.base/"vol/A\(i).app", id: "com.spot.a\(i)").path) }
        for i in 0..<40 { makeBundle(h.root/"Applications/D\(i).app", id: "com.disk.d\(i)") }
        h.runner.set("/usr/bin/mdfind kMDItemContentType == 'com.apple.application-bundle'",
                     stdout: paths.joined(separator: "\n"))
        expectEqual(InstalledApps.collect(env: h.env, runner: h.runner), nil)
        // Spotlight unavailable: nil even with enough apps on disk.
        let h2 = FakeHome(); defer { h2.cleanup() }
        for i in 0..<25 { makeBundle(h2.root/"Applications/A\(i).app", id: "com.x.a\(i)") }
        expectEqual(InstalledApps.collect(env: h2.env, runner: h2.runner), nil)
    }
}

// MARK: - Helpers

/// `now` defaults to 60 days ahead, so freshly made files count as untouched for 30 days.
private func lctx(_ h: FakeHome, installed: Set<String>?, fda: Bool = true,
                  running: RunningSet = RunningSet(), env: CleanerEnvironment? = nil,
                  now: Date = Date().addingTimeInterval(60 * 86400)) -> ScanContext {
    ScanContext(env: env ?? h.env, hasFullDiskAccess: fda, running: running, installedBundleIDs: installed,
                runner: h.runner, now: now)
}

private func setMTime(_ u: URL, _ d: Date) {
    try? FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: u.path)
}

private func writePlist(_ url: URL, _ dict: [String: Any]) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    FileManager.default.createFile(atPath: url.path, contents: data)
}

@discardableResult
private func makeBundle(_ url: URL, id: String) -> URL {
    writePlist(url/"Contents/Info.plist", ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL",
                                           "CFBundleName": url.deletingPathExtension().lastPathComponent])
    return url
}
