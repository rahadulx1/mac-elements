import Foundation
import CleanerKit

func pathRulesTests() {
    let h = FakeHome(); defer { h.cleanup() }
    let rules = PathRules(env: h.env)
    let home = h.home, root = h.root

    // Brief tests
    test("allowsChildOfCaches")        { expect(ck(rules, home/"Library/Caches/com.foo")) }
    test("refusesTheRootItself")       { expect(!ck(rules, home/"Library/Caches")) }
    test("refusesPrefixLookalike")     { expect(!ck(rules, home/"Library/Caches2/x")) }
    test("refusesDocuments")           { expect(!ck(rules, home/"Documents/a")) }
    test("refusesSystem")              { expect(!ck(rules, root/"System/Library/Caches/x")) }
    test("refusesDotDotEscape") {
        expect(!ck(rules, URL(fileURLWithPath: home.path + "/Library/Caches/../../Documents/a")))
        expect(!ck(rules, URL(fileURLWithPath: home.path + "/Library/Caches/a/..")))
        expect(!ck(rules, URL(fileURLWithPath: home.path + "/Library/Caches/a/.")))
        expect(!ck(rules, URL(fileURLWithPath: home.path + "/Library/Caches/./a")))
    }
    test("refusesParentSymlinkEscape") {
        let docs = h.dir("Documents")
        h.file("Documents/a", bytes: 10)
        let link = h.symlink("Library/Caches/link", to: docs)
        expect(!ck(rules, link/"a"))
        // a symlink pointing at /System-like root dirs is refused too
        let sys = h.dir("System/Library", in: root)
        let link2 = h.symlink("Library/Caches/syslink", to: sys)
        expect(!ck(rules, link2/"Caches"))
    }
    test("symlinkLeafIsDeletedNotFollowed") {
        let docs = h.dir("Documents")
        h.file("Documents/big", bytes: 100_000)
        let link = h.symlink("Library/Caches/doclink", to: docs)
        expect(ck(rules, link))
        expect(allocatedSize(of: link) < 1024)
    }
    test("privateVarAliasMatches") {
        expect(home.path.hasPrefix("/var/"), "FakeHome expected under /var, got \(home.path)")
        h.dir("Library/Caches/com.foo")
        let alias = URL(fileURLWithPath: "/private" + home.path + "/Library/Caches/com.foo")
        expect(ck(rules, alias))
        // and the other way round: env given as /private/var, url as /var
        var env = h.env
        env.home = URL(fileURLWithPath: "/private" + home.path)
        expect(ck(PathRules(env: env), home/"Library/Caches/com.foo"))
        // a root that doesn't exist yet still resolves through /private
        expect(ck(rules, URL(fileURLWithPath: "/private" + home.path + "/Library/Logs/x.log")))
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
        expect(allocatedSize(of: d) < 10_000)   // contents unreadable: not counted, no crash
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
            expect(ck(rules, home/rel), rel)
        }
        // Shared system locations need a password: never allowed.
        for rel in ["Library/Caches/x", "Library/Logs/x", "private/var/log/x.gz", "Library/Updates/x"] {
            expect(!ck(rules, root/rel), rel)
        }
        expect(ck(rules, h.tmp/"old-item"))
        expect(!ck(rules, h.tmp))
        expect(!ck(rules, home/"Library/Developer/Xcode/UserData/x"))
        expect(!ck(rules, home/".npm/other"))
        expect(!ck(rules, home/"Library/Messages/Attachments/x"))
        expect(!ck(rules, root/"private/var/logx/y"))
        expect(!ck(rules, home/"Library/Mail/V10/MailData/x"))
    }
    test("volumeTrashIsUidScoped") {
        let uid = getuid()
        expect(ck(rules, h.volumes/"Ext/.Trashes/\(uid)/file"))
        expect(!ck(rules, h.volumes/"Ext/.Trashes/\(uid)"))
        expect(!ck(rules, h.volumes/"Ext/.Trashes/\(uid + 1)/file"))
        expect(!ck(rules, h.volumes/"Ext/.Trashes"))
        expect(!ck(rules, h.volumes/"Ext/data"))
    }
    test("ruleC_containers") {
        expect(ck(rules, home/"Library/Containers/com.foo/Data/Library/Caches/x"))
        expect(ck(rules, home/"Library/Containers/com.apple.Safari/Data/Library/Caches/x/y"))
        expect(ck(rules, home/"Library/Group Containers/group.com.foo/Library/Caches/x"))
        expect(ck(rules, home/"Library/Containers/com.apple.mail/Data/Library/Mail Downloads/a.pdf"))
        expect(!ck(rules, home/"Library/Containers/com.foo/Data/Library/Caches"))
        expect(!ck(rules, home/"Library/Containers/com.foo/Data/Documents/x"))
        expect(!ck(rules, home/"Library/Containers/com.foo"))
        expect(!ck(rules, home/"Library/Containers/com.foo/Data/Library/Preferences/x.plist"))
        expect(!ck(rules, home/"Library/Group Containers/group.com.foo/Library/Application Support/x"))
        expect(!ck(rules, home/"Library/Containers/com.other/Data/Library/Mail Downloads/a.pdf"))
        expect(!ck(rules, home/"Library/Containers/com.apple.mail/Data/Library/Mail Downloads"))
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
            expect(ck(rules, home/(support + rel)), rel)
        }
        for rel in ["Slack", "Slack/storage", "Slack/Service Worker", "Slack/Service Worker/Database",
                    "Slack/Crashpad", "Slack/Crashpad/pending/x", "Slack/Cookies", "Slack/Default/Cookies",
                    "Slack/cache2", "Slack/Caches", "Google/Chrome/Default/History",
                    "Google/Chrome/Default/Service Worker/Database", "A/b/c/d/Cache", "A/b/c/d/Cache/x"] {
            expect(!ck(rules, home/(support + rel)), rel)
        }
        // denylist still wins inside Application Support
        expect(!ck(rules, home/(support + "Elements/Cache")))
        expect(!ck(rules, home/(support + "MobileSync/Cache")))
    }
    test("ruleP1_downloadsInstallers") {
        expect(ck(rules, home/"Downloads/Foo.dmg"))
        expect(ck(rules, home/"Downloads/Bar.PKG"))
        expect(!ck(rules, home/"Downloads/notes.txt"))
        expect(!ck(rules, home/"Downloads/sub/Foo.dmg"))
        expect(!ck(rules, home/"Downloads/Foo.dmg/inner"))
        expect(!ck(rules, home/"Downloads"))
    }
    test("ruleP2_macOSInstallers") {
        expect(ck(rules, root/"Applications/Install macOS Sequoia.app"))
        expect(!ck(rules, root/"Applications/Install macOS Sequoia.app/Contents/x"))
        expect(!ck(rules, root/"Applications/Safari.app"))
        expect(!ck(rules, root/"Applications/Install macOS Sequoia"))
        expect(!ck(rules, root/"Applications/Sub/Install macOS Sequoia.app"))
    }
    test("ruleP3_ipsw") {
        expect(ck(rules, home/"Library/iTunes/iPhone Software Updates/iPhone_17.ipsw"))
        expect(ck(rules, home/"Library/iTunes/iPad software updates/x/y.IPSW"))
        expect(!ck(rules, home/"Library/iTunes/iPhone Software Updates/notes.txt"))
        expect(!ck(rules, home/"Library/iTunes/iPhone Software Updates"))
        expect(!ck(rules, home/"Library/iTunes/Music/x.ipsw"))
        expect(!ck(rules, home/"Library/iTunes/x.ipsw"))
    }

    // Denylist
    test("denylistInBundle") {
        expect(!ck(rules, home/"Library/Caches/Foo.app/Contents/x"))
        expect(!ck(rules, root/"Library/Caches/Foo.APP/contents/x"))
        expect(!ck(rules, URL(fileURLWithPath: "/Applications/Foo.app/Contents/x")))
        expect(ck(rules, home/"Library/Caches/com.foo.app/x"))
    }
    test("denylistOtherEntries") {
        for rel in ["Library/Keychains/x", "Library/Preferences/com.foo.plist", "Library/Mobile Documents/x",
                    "Library/Application Support/MobileSync/x", "Pictures/x", "Desktop/x",
                    "Library/Application Support/Elements/x"] {
            expect(!ck(rules, home/rel), rel)
        }
        for rel in ["usr/lib/x", "bin/x", "sbin/x", "private/var/db/x", "private/var/vm/x", "Library/Apple/x"] {
            expect(!ck(rules, root/rel), rel)
        }
        let denied = rules.deniedPrefixes
        expect(denied.contains { $0.hasSuffix("/home/Documents") })
        expect(denied.contains { $0.hasSuffix("/root/System") })
    }
    test("deniedIsCaseInsensitive") {
        // APFS is case-insensitive by default: ~/documents is ~/Documents
        h.dir("Documents")
        expect(!ck(rules, home/"documents/a"))
        expect(!ck(rules, home/"DESKTOP/a"))
        // where deny overlaps an allow rule (rule E), a differently-cased name is still denied
        expect(!ck(rules, home/"Library/Application Support/elements/Cache"))
        expect(!ck(rules, home/"Library/Application Support/mobilesync/Cache/x"))
    }
    test("symlinkedProtectedFolderProtectsItsTarget") {
        // ~/Documents is a link into an allowed root: the real folder is still protected.
        let h2 = FakeHome(); defer { h2.cleanup() }
        let real = h2.dir("Library/Caches/RealDocs")
        h2.file("a", bytes: 10, in: real)
        h2.symlink("Documents", to: real)
        let r = PathRules(env: h2.env)
        expect(!ck(r, real/"a"))
        expect(!ck(r, real))
        // and a root containing protected data is dropped as a whole
        expect(!ck(r, h2.home/"Library/Caches/other"))
        expect(ck(r, h2.home/"Library/Logs/x"))
    }
    test("rootsAreResolved") {
        expect(rules.allowedRoots.allSatisfy { !$0.hasPrefix("/var/") })
        expect(rules.allowedRoots.contains(realHomePath(h) + "/Library/Caches"))
        expect(rules.deniedPrefixes.allSatisfy { !$0.hasPrefix("/var/") })
    }
    test("symlinkedCategoryRootIsRefused") {
        // ~/.gradle/caches -> somewhere else: nothing below it is allowed through the link
        let h2 = FakeHome(); defer { h2.cleanup() }
        let elsewhere = h2.dir("elsewhere", in: h2.base)
        h2.file("elsewhere/x", bytes: 10, in: h2.base)
        h2.symlink(".gradle/caches", to: elsewhere)
        let r = PathRules(env: h2.env)
        expect(!r.check(h2.home/".gradle/caches"))           // the root itself is never a target
        expect(!r.check(h2.home/".gradle/caches/x"))         // but nothing through it
        expect(r.check(h2.home/".m2/repository/x") == false) // parent missing: refused
    }
    test("rootThatContainsProtectedDataIsDropped") {
        // A broken environment where tmp == home must not open up the home folder.
        var env = h.env
        env.tmp = h.home
        let r = PathRules(env: env)
        expect(!ck(r, home/"Music/song.mp3"))
        expect(!ck(r, home/"Documents/a"))
        expect(ck(r, home/"Library/Caches/com.foo"))
    }
    test("refusesAncestorOfProtected") {
        var env = h.env
        env.tmp = h.base   // tmp contains home
        let r = PathRules(env: env)
        expect(!ck(r, h.base/"home"))
        expect(!ck(r, h.base/"root"))
    }
    test("runningBundleAndItsAncestorsAreRefused") {
        // e.g. App Translocation: /private/var/folders/…/T/AppTranslocation/<uuid>/d/Elements.app
        let app = h.dir("AppTranslocation/U1/d/Elements.app/Contents/MacOS", in: h.tmp)
            .deletingLastPathComponent().deletingLastPathComponent()
        let r = PathRules(env: h.env, appBundle: app)
        expect(!ck(r, app))
        expect(!ck(r, h.tmp/"AppTranslocation"))
        expect(!ck(r, h.tmp/"AppTranslocation/U1/d"))
        expect(!ck(r, app/"Resources"))
        expect(ck(r, h.tmp/"other-item"))
        expect(r.deniedPrefixes.contains { $0.hasSuffix("/d/Elements.app") })
        // a non-.app main bundle (test runner, CLI) adds nothing
        let plain = PathRules(env: h.env, appBundle: h.base/"tool")
        expectEqual(plain.deniedPrefixes.count, r.deniedPrefixes.count - 1)
    }
    test("refusesRelativeAndEmpty") {
        expect(!ck(rules, URL(fileURLWithPath: "Library/Caches/x", relativeTo: nil)))
        expect(!ck(rules, URL(string: "https://example.com/Library/Caches/x")!))
        expect(!ck(rules, URL(fileURLWithPath: "/")))
    }

    // checkLeftover
    test("checkLeftover") {
        expect(ckL(rules, home/"Library/Preferences/com.foo.app.plist"))
        expect(!ckL(rules, home/"Library/Preferences/com.foo.app"))
        expect(ckL(rules, home/"Library/Application Support/com.foo.app"))
        expect(ckL(rules, home/"Library/Containers/com.foo.app"))
        expect(ckL(rules, home/"Library/Caches/com.foo.app"))
        expect(ckL(rules, home/"Library/Saved Application State/com.foo.app.savedState"))
        expect(ckL(rules, home/"Library/HTTPStorages/com.foo.app"))
        expect(ckL(rules, home/"Library/WebKit/com.foo.app"))
        expect(ckL(rules, home/"Library/LaunchAgents/com.foo.agent.plist"))
        expect(!ckL(rules, home/"Library/LaunchAgents/com.foo.agent"))
        // deeper below an app folder; never the root itself
        expect(ckL(rules, home/"Library/Application Support/BraveSoftware/Brave-Browser"))
        expect(!ckL(rules, home/"Library/Application Support"))
        expect(!ckL(rules, home/"Library/Preferences/ByHost/com.foo.app.plist"))
        expect(!ckL(rules, home/"Library/Application Support/com.apple.sharedfilelist/x/com.foo.sfl4"))
        expect(!ckL(rules, home/"Library/Application Support/Elements/x"))
        // removed-app roots: XDG folders, logs, group containers, app dot-folders
        expect(ckL(rules, home/".config/zed"))
        expect(ckL(rules, home/".local/share/karabiner"))
        expect(ckL(rules, home/"Library/Logs/Zed"))
        expect(ckL(rules, home/"Library/Group Containers/EG27766DY7.com.wacom.Driver"))
        expect(ckL(rules, home/"Library/Application Scripts/org.pqrs.Karabiner"))
        expect(ckL(rules, home/".vscode-oss"))
        expect(!ckL(rules, home/".config"))
        expect(!ckL(rules, home/".ssh"))
        expect(!ckL(rules, home/".Trash"))
        expect(!ckL(rules, home/".zshrc"))
        expect(!ckL(rules, home/".gradle"))
        expect(!ckL(rules, home/"notdot"))
        expect(!ckL(rules, home/"Library/Group Containers/group.com.apple.notes"))
        // still denied
        expect(!ckL(rules, home/"Library/Keychains/login.keychain-db"))
        expect(!ckL(rules, home/"Library/Application Support/MobileSync"))
        expect(!ckL(rules, home/"Documents/com.foo.app"))
        // Apple and Elements
        expect(!ckL(rules, home/"Library/Preferences/com.apple.finder.plist"))
        expect(!ckL(rules, home/"Library/Containers/com.apple.mail"))
        expect(!ckL(rules, home/"Library/Caches/COM.APPLE.Safari"))
        expect(!ckL(rules, home/"Library/Preferences/systemgroup.com.apple.x.plist"))
        expect(!ckL(rules, home/"Library/Containers/group.com.apple.notes"))
        expect(!ckL(rules, home/"Library/Application Support/ABCDE12345.Com.Apple.thing"))
        expect(!ckL(rules, home/"Library/Preferences/com.local.elements.plist"))
        expect(!ckL(rules, home/"Library/Containers/com.local.elements"))
        expect(!ckL(rules, home/"Library/Application Support/Elements"))
        expect(!ckL(rules, home/"Library/Application Support/elements"))
        // not a leftover root
        expect(!ckL(rules, home/"Library/Keychains2/com.foo.app"))
        expect(!ckL(rules, home/"Library/com.foo.app"))
        expect(!ckL(rules, URL(fileURLWithPath: home.path + "/Library/Caches/../Keychains")))
        // check() still refuses Preferences
        expect(!ck(rules, home/"Library/Preferences/com.foo.app.plist"))
    }
    test("checkLeftoverParentSymlinkEscape") {
        let docs = h.dir("Documents")
        h.file("Documents/com.foo.app", bytes: 10)
        h.symlink("Library/WebKitLink", to: docs)
        expect(!ckL(rules, home/"Library/WebKitLink/com.foo.app"))
    }
    test("unresolvableParentLinksAreRefused") {
        // Mid-path links realpath can't resolve (dangling, EACCES, ELOOP) must never be
        // treated as literal directory names.
        let h2 = FakeHome(); defer { h2.cleanup() }
        let locked = h2.dir("private/var/db/locked/inner", in: h2.root).deletingLastPathComponent()
        let lockedDocs = h2.dir("Documents/locked/inner").deletingLastPathComponent()
        h2.symlink("Library/Caches/evil", to: locked/"inner", in: h2.root)
        h2.symlink("Library/Caches/dangle", to: h2.home/"Documents/notyet")
        h2.symlink("Library/Caches/loop1", to: h2.home/"Library/Caches/loop2")
        h2.symlink("Library/Caches/loop2", to: h2.home/"Library/Caches/loop1")
        // leftover roots that are themselves unresolvable links
        h2.symlink("Library/HTTPStorages", to: h2.home/"Documents/notyet2")
        h2.symlink("Library/WebKit", to: lockedDocs/"inner")
        h2.symlink("Library/LaunchAgents", to: h2.home/"Library/LaunchAgents")
        chmod(locked.path, 0); chmod(lockedDocs.path, 0)
        defer { chmod(locked.path, 0o755); chmod(lockedDocs.path, 0o755) }
        let r = PathRules(env: h2.env)
        expect(!r.check(h2.root/"Library/Caches/evil/x"), "EACCES")
        expect(!r.check(h2.home/"Library/Caches/dangle/a"), "dangling")
        expect(!r.check(h2.home/"Library/Caches/loop1/a"), "ELOOP")
        expect(!r.check(h2.home/"Library/Caches/missing/a"), "missing parent")
        expect(!r.checkLeftover(h2.home/"Library/HTTPStorages/com.foo.app"), "dangling")
        expect(!r.checkLeftover(h2.home/"Library/WebKit/com.foo.app"), "EACCES")
        expect(!r.checkLeftover(h2.home/"Library/LaunchAgents/com.foo.agent.plist"), "ELOOP")
        // the links themselves (as leaves) are still judged as links
        expect(r.check(h2.home/"Library/Caches/dangle"))
    }
}

private func realHomePath(_ h: FakeHome) -> String {
    guard let p = realpath(h.home.path, nil) else { return h.home.path }
    defer { free(p) }
    return String(cString: p)
}

/// Checks with the parent folder created first (targets' parents must exist), so a refusal
/// is about the rule, not a missing folder. Only creates inside the test's temp tree and never
/// for paths with `..`.
func ck(_ r: PathRules, _ url: URL) -> Bool { makeParent(url); return r.check(url) }
func ckL(_ r: PathRules, _ url: URL) -> Bool { makeParent(url); return r.checkLeftover(url) }

private func makeParent(_ url: URL) {
    guard url.isFileURL, url.path.contains("/CleanerKitTests-"),
          !url.pathComponents.contains("..") else { return }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
}
