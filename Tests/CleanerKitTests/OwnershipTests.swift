import Foundation
import CleanerKit

func ownershipTests() {
    test("ownerFromBundleIDInPath") {
        let h = FakeHome(); defer { h.cleanup() }
        let c = h.home/"Library/Caches"
        expectEqual(Ownership.owner(forPath: c/"com.foo.app", env: h.env), .bundleID("com.foo.app"))
        expectEqual(Ownership.owner(forPath: c/"com.foo.app/sub/x", env: h.env), .bundleID("com.foo.app"))
        expectEqual(Ownership.owner(forPath: h.home/"Library/Saved Application State/com.foo.app.savedState",
                                    env: h.env), .bundleID("com.foo.app"))
    }
    test("ownerFromContainers") {
        let h = FakeHome(); defer { h.cleanup() }
        let l = h.home/"Library"
        expectEqual(Ownership.owner(forPath: l/"Containers/com.foo.app/Data/Library/Caches/x", env: h.env),
                    .bundleID("com.foo.app"))
        expectEqual(Ownership.owner(forPath: l/"Group Containers/ABCDE12345.com.foo.shared/Library/Caches/x",
                                    env: h.env), .bundleID("com.foo.shared"))
        expectEqual(Ownership.owner(forPath: l/"Group Containers/group.com.foo.app/Library/Caches/x", env: h.env),
                    .bundleID("com.foo.app"))
    }
    test("ownerFromMap") {
        let h = FakeHome(); defer { h.cleanup() }
        let c = h.home/"Library/Caches", s = h.home/"Library/Application Support"
        expectEqual(Ownership.owner(forPath: c/"Google/Chrome/Default", env: h.env), .bundleID("com.google.Chrome"))
        expectEqual(Ownership.owner(forPath: s/"Google/Chrome/Default/Cache", env: h.env),
                    .bundleID("com.google.Chrome"))
        expectEqual(Ownership.owner(forPath: s/"Slack/Cache", env: h.env), .bundleID("com.tinyspeck.slackmacgap"))
        expectEqual(Ownership.owner(forPath: c/"Homebrew/downloads", env: h.env), .process("brew"))
        expectEqual(Ownership.owner(forPath: h.home/".npm/_cacache/x", env: h.env), .process("node"))
        expectEqual(Ownership.owner(forPath: h.home/".gradle/caches/x", env: h.env), .process("java"))
        expectEqual(Ownership.owner(forPath: c/"JetBrains/IntelliJIdea2024.1", env: h.env), .process("idea"))
        expectEqual(Ownership.owner(forPath: c/"firefox/Profiles/a/cache2", env: h.env),
                    .bundleID("org.mozilla.firefox"))
    }
    test("ownerFromTwoComponentIDs") {
        let h = FakeHome(); defer { h.cleanup() }
        let c = h.home/"Library/Caches", s = h.home/"Library/Application Support"
        expectEqual(Ownership.owner(forPath: c/"md.obsidian", env: h.env), .bundleID("md.obsidian"))
        expectEqual(Ownership.owner(forPath: s/"notion.id/Cache/x", env: h.env), .bundleID("notion.id"))
        expectEqual(Ownership.owner(forPath: h.home/"Library/Saved Application State/md.obsidian.savedState",
                                    env: h.env), .bundleID("md.obsidian"))
        // Leftover matching keeps its 3-component rule.
        expectEqual(normalizeBundleName("md.obsidian"), nil)
    }
    test("developerFolderOwnedByXcode") {
        let h = FakeHome(); defer { h.cleanup() }
        let d = h.home/"Library/Developer"
        for rel in ["Xcode/DerivedData/App-abc", "Xcode/Archives/2026-12-01", "Xcode/iOS DeviceSupport/18.2",
                    "CoreSimulator/Caches/dyld", "CoreSimulator/Devices/UDID"] {
            expectEqual(Ownership.owner(forPath: d/rel, env: h.env), .bundleID("com.apple.dt.Xcode"))
        }
    }
    test("runningMatchesHelpersAndShortIDs") {
        let r = RunningSet(bundleIDs: ["com.foo.App", "md.obsidian.helper"])
        expect(r.isRunning(.bundleID("com.foo.app.helper")), "owner is a helper of a running app")
        expect(r.isRunning(.bundleID("COM.FOO")), "short id of a running app")
        expect(r.isRunning(.bundleID("md.obsidian")), "running helper of the owner")
        expect(!r.isRunning(.bundleID("com.foo.apple")), "not at a dot boundary")
        expect(!r.isRunning(.bundleID("com.fo")))
        expect(!r.isRunning(.bundleID("org.other.app")))
    }
    test("unknownOwnerIsNil") {
        let h = FakeHome(); defer { h.cleanup() }
        expectEqual(Ownership.owner(forPath: h.home/"Library/Caches/randomthing", env: h.env), nil)
        expectEqual(Ownership.owner(forPath: h.home/"Library/Logs/DiagnosticReports/a.ips", env: h.env), nil)
        expectEqual(Ownership.owner(forPath: URL(fileURLWithPath: "/elsewhere/x"), env: h.env), nil)
    }
    test("runningByProcessName") {
        expect(RunningSet(processNames: ["brew"]).isRunning(.process("brew")))
        expect(!RunningSet(processNames: ["brew"]).isRunning(.process("npm")))
    }
    test("runningLiveSeesThisProcess") {
        let live = RunningSet.live()
        expect(live.processNames.contains(ProcessInfo.processInfo.processName), "\(live.processNames.count) names")
        expect(live.processNames.count > 5)
    }
    test("runningAppItemWaitsForQuitInsteadOfBeingDisabled") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/com.foo.app/x", bytes: 50_000)
        h.file("Library/Caches/com.bar.app/x", bytes: 10_000)
        h.file("Library/Caches/Homebrew/downloads/y", bytes: 10_000)
        let running = RunningSet(bundleIDs: ["com.foo.app"], processNames: ["brew"])
        let ctx = ScanContext(env: h.env, hasFullDiskAccess: true, running: running, runner: h.runner)
        let items = Scanner.scan(.userCaches, ctx)
        let foo = items.first { $0.title == "com.foo.app" }
        let bar = items.first { $0.title == "com.bar.app" }
        expectEqual(foo?.disabledReason, nil)
        expectEqual(foo?.waitsForQuit, true)
        expectEqual(foo?.defaultSelected, true)
        expectEqual(foo?.owner, .bundleID("com.foo.app"))
        expect((foo?.size ?? 0) >= 50_000)
        expectEqual(bar?.disabledReason, nil)
        expectEqual(bar?.waitsForQuit, false)
        expectEqual(bar?.defaultSelected, true)
        expectEqual(bar?.owner, .bundleID("com.bar.app"))
        let brew = Scanner.scan(.developer, ctx).first { $0.title == "Homebrew cache" }
        expectEqual(brew?.waitsForQuit, true)
        expectEqual(brew?.owner, .process("brew"))
    }
    test("appleUnprefixedCachesSkipped") {
        let h = FakeHome(); defer { h.cleanup() }
        for n in ["GeoServices", "Metadata", "PassKit", "familycircled", "SiriTTS", "com.apple", "CloudKit",
                  "FamilyCircle", "ColorSync", "Siri", "sharedfilelistd", "storeassetd", "GameKit",
                  "icloudmailagent", "DuetExpertCenter", "AddressBook", "FontRegistry", "MobileSoftwareUpdate",
                  "com.foo"] {
            h.file("Library/Caches/\(n)/x", bytes: 10)
        }
        let items = Catalog.items(.userCaches, ScanContext(env: h.env, hasFullDiskAccess: true, runner: h.runner))
        expectEqual(items.map(\.title), ["com.foo"])
    }
}
