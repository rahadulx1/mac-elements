import Foundation
import CleanerKit

func pathRulesTests() {
    let h = FakeHome(); defer { h.cleanup() }
    let rules = PathRules(env: h.env)
    let home = h.home, root = h.root

    // Brief tests
    test("allowsChildOfCaches")        { expect(rules.check(home/"Library/Caches/com.foo")) }
    test("refusesTheRootItself")       { expect(!rules.check(home/"Library/Caches")) }
    test("refusesPrefixLookalike")     { expect(!rules.check(home/"Library/Caches2/x")) }
    test("refusesDocuments")           { expect(!rules.check(home/"Documents/a")) }
    test("refusesSystem")              { expect(!rules.check(root/"System/Library/Caches/x")) }
    test("refusesDotDotEscape") {
        expect(!rules.check(URL(fileURLWithPath: home.path + "/Library/Caches/../../Documents/a")))
        expect(!rules.check(URL(fileURLWithPath: home.path + "/Library/Caches/a/..")))
        expect(!rules.check(URL(fileURLWithPath: home.path + "/Library/Caches/a/.")))
        expect(!rules.check(URL(fileURLWithPath: home.path + "/Library/Caches/./a")))
    }
    test("refusesParentSymlinkEscape") {
        let docs = h.dir("Documents")
        h.file("Documents/a", bytes: 10)
        let link = h.symlink("Library/Caches/link", to: docs)
        expect(!rules.check(link/"a"))
        // a symlink pointing at /System-like root dirs is refused too
        let sys = h.dir("System/Library", in: root)
        let link2 = h.symlink("Library/Caches/syslink", to: sys)
        expect(!rules.check(link2/"Caches"))
    }
    test("symlinkLeafIsDeletedNotFollowed") {
        let docs = h.dir("Documents")
        h.file("Documents/big", bytes: 100_000)
        let link = h.symlink("Library/Caches/doclink", to: docs)
        expect(rules.check(link))
        expect(allocatedSize(of: link) < 1024)
    }
    test("privateVarAliasMatches") {
        expect(home.path.hasPrefix("/var/"), "FakeHome expected under /var, got \(home.path)")
        h.dir("Library/Caches/com.foo")
        let alias = URL(fileURLWithPath: "/private" + home.path + "/Library/Caches/com.foo")
        expect(rules.check(alias))
        // and the other way round: env given as /private/var, url as /var
        var env = h.env
        env.home = URL(fileURLWithPath: "/private" + home.path)
        expect(PathRules(env: env).check(home/"Library/Caches/com.foo"))
        // a root that doesn't exist yet still resolves through /private
        expect(rules.check(URL(fileURLWithPath: "/private" + home.path + "/Library/Logs/x.log")))
    }
    test("sizeCountsNestedFiles") {
        let d = h.dir("Library/Caches/sized")
        h.file("a", bytes: 10_000, in: d)
        h.file("sub/b", bytes: 10_000, in: d)
        h.file("sub/deeper/c", bytes: 10_000, in: d)
        expect(allocatedSize(of: d) >= 30_000)
        expect(allocatedSize(of: d/"a") >= 10_000)
    }

    // Sizing edge cases
    test("sizeDoesNotFollowNestedSymlinks") {
        h.file("Documents/huge", bytes: 2_000_000)
        let d = h.dir("Library/Caches/withlink")
        h.file("small", bytes: 10, in: d)
        h.symlink("todocs", to: home/"Documents", in: d)
        expect(allocatedSize(of: d) < 1_000_000)
    }
    test("sizeMissingIsZero") { expectEqual(allocatedSize(of: home/"nope/nothing"), 0) }
    test("sizeUnreadableIsZeroNotCrash") {
        let d = h.dir("Library/Caches/locked")
        h.file("x", bytes: 10_000, in: d)
        chmod(d.path, 0)
        defer { chmod(d.path, 0o755) }
        _ = allocatedSize(of: d)   // must not throw / crash
    }

    // Allowed roots
    test("allowsCategoryRoots") {
        for rel in ["Library/Logs/x", "Library/Application Support/CrashReporter/x",
                    "Library/Saved Application State/com.foo.savedState",
                    "Library/Developer/Xcode/DerivedData/x", "Library/Developer/Xcode/Archives/x",
                    "Library/Developer/Xcode/iOS DeviceSupport/x", "Library/Developer/Xcode/watchOS DeviceSupport/x",
                    "Library/Developer/Xcode/tvOS DeviceSupport/x", "Library/Developer/Xcode/visionOS DeviceSupport/x",
                    "Library/Developer/Xcode/Products/x", "Library/Developer/CoreSimulator/Caches/x",
                    "Library/Developer/CoreSimulator/Devices/x", ".npm/_cacache/x", "Library/pnpm/store/x",
                    ".cargo/registry/cache/x", ".cargo/registry/src/x", ".cargo/git/checkouts/x", "go/pkg/mod/x",
                    ".gradle/caches/x", ".m2/repository/x", ".bun/install/cache/x", ".composer/cache/x",
                    "Library/Messages/Caches/x", ".Trash/x"] {
            expect(rules.check(home/rel), rel)
        }
        for rel in ["Library/Caches/x", "Library/Logs/x", "private/var/log/x.gz", "Library/Updates/x"] {
            expect(rules.check(root/rel), rel)
        }
        expect(rules.check(h.tmp/"old-item"))
        expect(!rules.check(h.tmp))
        expect(!rules.check(home/"Library/Developer/Xcode/UserData/x"))
        expect(!rules.check(home/".npm/other"))
        expect(!rules.check(home/"Library/Messages/Attachments/x"))
        expect(!rules.check(root/"private/var/logx/y"))
        expect(!rules.check(home/"Library/Mail/V10/MailData/x"))
    }
    test("volumeTrashIsUidScoped") {
        let uid = getuid()
        expect(rules.check(h.volumes/"Ext/.Trashes/\(uid)/file"))
        expect(!rules.check(h.volumes/"Ext/.Trashes/\(uid)"))
        expect(!rules.check(h.volumes/"Ext/.Trashes/\(uid + 1)/file"))
        expect(!rules.check(h.volumes/"Ext/.Trashes"))
        expect(!rules.check(h.volumes/"Ext/data"))
    }
    test("ruleC_containers") {
        expect(rules.check(home/"Library/Containers/com.foo/Data/Library/Caches/x"))
        expect(rules.check(home/"Library/Containers/com.apple.Safari/Data/Library/Caches/x/y"))
        expect(rules.check(home/"Library/Group Containers/group.com.foo/Library/Caches/x"))
        expect(rules.check(home/"Library/Containers/com.apple.mail/Data/Library/Mail Downloads/a.pdf"))
        expect(!rules.check(home/"Library/Containers/com.foo/Data/Library/Caches"))
        expect(!rules.check(home/"Library/Containers/com.foo/Data/Documents/x"))
        expect(!rules.check(home/"Library/Containers/com.foo"))
        expect(!rules.check(home/"Library/Containers/com.foo/Data/Library/Preferences/x.plist"))
        expect(!rules.check(home/"Library/Group Containers/group.com.foo/Library/Application Support/x"))
        expect(!rules.check(home/"Library/Containers/com.other/Data/Library/Mail Downloads/a.pdf"))
        expect(!rules.check(home/"Library/Containers/com.apple.mail/Data/Library/Mail Downloads"))
    }
    test("ruleE_electronCaches") {
        let support = "Library/Application Support/"
        for rel in ["Slack/Cache", "Slack/Cache/data_1", "Slack/Code Cache/js", "discord/GPUCache",
                    "Code/CachedData/abc", "Code/CachedExtensionVSIXs/x.vsix", "Code/logs/20260101",
                    "Notion/Service Worker/CacheStorage/x", "Notion/Service Worker/ScriptCache",
                    "Slack/Crashpad/completed/x.dmp", "Figma/DawnCache", "Figma/DawnGraphiteCache",
                    "Figma/DawnWebGPUCache", "Figma/ShaderCache", "Figma/GrShaderCache",
                    "Microsoft Edge/Default/Cache/x", "Code/User/CachedData",
                    "Google/Chrome/Default/Code Cache/x", "BraveSoftware/Brave-Browser/Profile 1/GPUCache",
                    "Arc/User Data/Default/Service Worker/CacheStorage/y"] {
            expect(rules.check(home/(support + rel)), rel)
        }
        for rel in ["Slack", "Slack/storage", "Slack/Service Worker", "Slack/Service Worker/Database",
                    "Slack/Crashpad", "Slack/Crashpad/pending/x", "Slack/Cookies", "Slack/Default/Cookies",
                    "Slack/cache2", "Slack/Caches", "Google/Chrome/Default/History",
                    "Google/Chrome/Default/Service Worker/Database", "A/b/c/d/Cache", "A/b/c/d/Cache/x"] {
            expect(!rules.check(home/(support + rel)), rel)
        }
        // denylist still wins inside Application Support
        expect(!rules.check(home/(support + "Elements/Cache")))
        expect(!rules.check(home/(support + "MobileSync/Cache")))
    }
    test("ruleP1_downloadsInstallers") {
        expect(rules.check(home/"Downloads/Foo.dmg"))
        expect(rules.check(home/"Downloads/Bar.PKG"))
        expect(!rules.check(home/"Downloads/notes.txt"))
        expect(!rules.check(home/"Downloads/sub/Foo.dmg"))
        expect(!rules.check(home/"Downloads/Foo.dmg/inner"))
        expect(!rules.check(home/"Downloads"))
    }
    test("ruleP2_macOSInstallers") {
        expect(rules.check(root/"Applications/Install macOS Sequoia.app"))
        expect(!rules.check(root/"Applications/Install macOS Sequoia.app/Contents/x"))
        expect(!rules.check(root/"Applications/Safari.app"))
        expect(!rules.check(root/"Applications/Install macOS Sequoia"))
        expect(!rules.check(root/"Applications/Sub/Install macOS Sequoia.app"))
    }
    test("ruleP3_ipsw") {
        expect(rules.check(home/"Library/iTunes/iPhone Software Updates/iPhone_17.ipsw"))
        expect(rules.check(home/"Library/iTunes/iPad software updates/x/y.IPSW"))
        expect(!rules.check(home/"Library/iTunes/iPhone Software Updates/notes.txt"))
        expect(!rules.check(home/"Library/iTunes/iPhone Software Updates"))
        expect(!rules.check(home/"Library/iTunes/Music/x.ipsw"))
        expect(!rules.check(home/"Library/iTunes/x.ipsw"))
    }

    // Denylist
    test("denylistInBundle") {
        expect(!rules.check(home/"Library/Caches/Foo.app/Contents/x"))
        expect(!rules.check(root/"Library/Caches/Foo.APP/contents/x"))
        expect(!rules.check(URL(fileURLWithPath: "/Applications/Foo.app/Contents/x")))
        expect(rules.check(home/"Library/Caches/com.foo.app/x"))
    }
    test("denylistOtherEntries") {
        for rel in ["Library/Keychains/x", "Library/Preferences/com.foo.plist", "Library/Mobile Documents/x",
                    "Library/Application Support/MobileSync/x", "Pictures/x", "Desktop/x",
                    "Library/Application Support/Elements/x"] {
            expect(!rules.check(home/rel), rel)
        }
        for rel in ["usr/lib/x", "bin/x", "sbin/x", "private/var/db/x", "private/var/vm/x", "Library/Apple/x"] {
            expect(!rules.check(root/rel), rel)
        }
        let denied = rules.deniedPrefixes
        expect(denied.contains { $0.hasSuffix("/home/Documents") })
        expect(denied.contains { $0.hasSuffix("/root/System") })
    }
    test("deniedIsCaseInsensitive") {
        // APFS is case-insensitive by default: ~/documents is ~/Documents
        h.dir("Documents")
        expect(!rules.check(home/"documents/a"))
        expect(!rules.check(home/"DESKTOP/a"))
        // where deny overlaps an allow rule (rule E), a differently-cased name is still denied
        expect(!rules.check(home/"Library/Application Support/elements/Cache"))
        expect(!rules.check(home/"Library/Application Support/mobilesync/Cache/x"))
    }
    test("symlinkedProtectedFolderProtectsItsTarget") {
        // ~/Documents is a link into an allowed root: the real folder is still protected.
        let h2 = FakeHome(); defer { h2.cleanup() }
        let real = h2.dir("Library/Caches/RealDocs")
        h2.file("a", bytes: 10, in: real)
        h2.symlink("Documents", to: real)
        let r = PathRules(env: h2.env)
        expect(!r.check(real/"a"))
        expect(!r.check(real))
        // and a root containing protected data is dropped as a whole
        expect(!r.check(h2.home/"Library/Caches/other"))
        expect(r.check(h2.home/"Library/Logs/x"))
    }
    test("rootsAreResolved") {
        expect(rules.allowedRoots.allSatisfy { !$0.hasPrefix("/var/") })
        expect(rules.allowedRoots.contains(realHomePath(h) + "/Library/Caches"))
        expect(rules.deniedPrefixes.allSatisfy { !$0.hasPrefix("/var/") })
    }
    test("symlinkedCategoryRootIsRefused") {
        // ~/.gradle/caches -> somewhere else: nothing below it is allowed through the link
        let elsewhere = h.dir("elsewhere", in: h.base)
        h.file("elsewhere/x", bytes: 10, in: h.base)
        h.symlink(".gradle/caches", to: elsewhere)
        expect(!rules.check(home/".gradle/caches/x"))
        expect(!PathRules(env: h.env).check(home/".gradle/caches/x"))
    }
    test("rootThatContainsProtectedDataIsDropped") {
        // A broken environment where tmp == home must not open up the home folder.
        var env = h.env
        env.tmp = h.home
        let r = PathRules(env: env)
        expect(!r.check(home/"Music/song.mp3"))
        expect(!r.check(home/"Documents/a"))
        expect(r.check(home/"Library/Caches/com.foo"))
    }
    test("refusesAncestorOfProtected") {
        var env = h.env
        env.tmp = h.base   // tmp contains home
        let r = PathRules(env: env)
        expect(!r.check(h.base/"home"))
        expect(!r.check(h.base/"root"))
    }
    test("runningBundleAndItsAncestorsAreRefused") {
        // e.g. App Translocation: /private/var/folders/…/T/AppTranslocation/<uuid>/d/Elements.app
        let app = h.dir("AppTranslocation/U1/d/Elements.app/Contents/MacOS", in: h.tmp)
            .deletingLastPathComponent().deletingLastPathComponent()
        let r = PathRules(env: h.env, appBundle: app)
        expect(!r.check(app))
        expect(!r.check(h.tmp/"AppTranslocation"))
        expect(!r.check(h.tmp/"AppTranslocation/U1/d"))
        expect(!r.check(app/"Resources"))
        expect(r.check(h.tmp/"other-item"))
        expect(r.deniedPrefixes.contains { $0.hasSuffix("/d/Elements.app") })
        // a non-.app main bundle (test runner, CLI) adds nothing
        let plain = PathRules(env: h.env, appBundle: h.base/"tool")
        expectEqual(plain.deniedPrefixes.count, r.deniedPrefixes.count - 1)
    }
    test("refusesRelativeAndEmpty") {
        expect(!rules.check(URL(fileURLWithPath: "Library/Caches/x", relativeTo: nil)))
        expect(!rules.check(URL(string: "https://example.com/Library/Caches/x")!))
        expect(!rules.check(URL(fileURLWithPath: "/")))
    }

    // checkLeftover
    test("checkLeftover") {
        expect(rules.checkLeftover(home/"Library/Preferences/com.foo.app.plist"))
        expect(!rules.checkLeftover(home/"Library/Preferences/com.foo.app"))
        expect(rules.checkLeftover(home/"Library/Application Support/com.foo.app"))
        expect(rules.checkLeftover(home/"Library/Containers/com.foo.app"))
        expect(rules.checkLeftover(home/"Library/Caches/com.foo.app"))
        expect(rules.checkLeftover(home/"Library/Saved Application State/com.foo.app.savedState"))
        expect(rules.checkLeftover(home/"Library/HTTPStorages/com.foo.app"))
        expect(rules.checkLeftover(home/"Library/WebKit/com.foo.app"))
        expect(rules.checkLeftover(home/"Library/LaunchAgents/com.foo.agent.plist"))
        expect(!rules.checkLeftover(home/"Library/LaunchAgents/com.foo.agent"))
        // direct children only
        expect(!rules.checkLeftover(home/"Library/Application Support/com.foo.app/data"))
        expect(!rules.checkLeftover(home/"Library/Application Support"))
        // still denied
        expect(!rules.checkLeftover(home/"Library/Keychains/login.keychain-db"))
        expect(!rules.checkLeftover(home/"Library/Application Support/MobileSync"))
        expect(!rules.checkLeftover(home/"Documents/com.foo.app"))
        // Apple and Elements
        expect(!rules.checkLeftover(home/"Library/Preferences/com.apple.finder.plist"))
        expect(!rules.checkLeftover(home/"Library/Containers/com.apple.mail"))
        expect(!rules.checkLeftover(home/"Library/Caches/COM.APPLE.Safari"))
        expect(!rules.checkLeftover(home/"Library/Preferences/com.local.elements.plist"))
        expect(!rules.checkLeftover(home/"Library/Containers/com.local.elements"))
        expect(!rules.checkLeftover(home/"Library/Application Support/Elements"))
        expect(!rules.checkLeftover(home/"Library/Application Support/elements"))
        // not a leftover root
        expect(!rules.checkLeftover(home/"Library/Logs/com.foo.app"))
        expect(!rules.checkLeftover(URL(fileURLWithPath: home.path + "/Library/Caches/../Keychains")))
        // check() still refuses Preferences
        expect(!rules.check(home/"Library/Preferences/com.foo.app.plist"))
    }
    test("checkLeftoverParentSymlinkEscape") {
        let docs = h.dir("Documents")
        h.file("Documents/com.foo.app", bytes: 10)
        h.symlink("Library/WebKitLink", to: docs)
        expect(!rules.checkLeftover(home/"Library/WebKitLink/com.foo.app"))
    }
    test("adminPrefixes") {
        expectEqual(PathRules.adminPrefixes, ["/Library/Caches/", "/Library/Logs/", "/private/var/log/",
                                             "/Library/Updates/", "/Applications/Install macOS "])
    }
}

private func realHomePath(_ h: FakeHome) -> String {
    guard let p = realpath(h.home.path, nil) else { return h.home.path }
    defer { free(p) }
    return String(cString: p)
}
