import Foundation
import CleanerKit

/// FakeRunner keys on the located full tool path ("<dir>/<tool> <args>"); `Tools` builds them.
private struct Tools {
    let dir: URL
    func stub(_ names: [String]) {
        for n in names {
            let u = dir / n
            FileManager.default.createFile(atPath: u.path, contents: Data("#!/bin/sh\n".utf8))
            chmod(u.path, 0o755)
        }
    }
    func key(_ tool: String, _ args: String...) -> String { ([(dir / tool).path] + args).joined(separator: " ") }
}

private func setup(_ h: FakeHome, tools: [String]) -> (ScanContext, Tools) {
    let bin = h.dir("bin", in: h.base)
    let t = Tools(dir: bin)
    t.stub(tools)
    var env = h.env
    env.toolSearchPaths = [bin.path]
    return (ScanContext(env: env, hasFullDiskAccess: true, runner: h.runner), t)
}

func toolItemsTests() {
    test("brewItemSizedFromDryRun") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["brew"])
        let old = h.file("opt/Cellar/wget/1.0/bin/wget", bytes: 5000).deletingLastPathComponent()
            .deletingLastPathComponent()
        let cached = h.file("Library/Caches/Homebrew/downloads/a", bytes: 5000)
        let missing = h.home / "nope"
        h.runner.set(t.key("brew", "cleanup", "--prune=all", "-s", "-n"),
                     stdout: "Would remove: \(old.path) (4.9KB)\nWould remove: \(cached.path) (4.9KB)\n"
                           + "Would remove: \(missing.path) (1MB)\nnoise\n")
        let items = ToolItems.items(.developer, ctx)
        expectEqual(items.count, 1)
        expectEqual(items[0].title, "Homebrew: old versions")
        expectEqual(items[0].action, .command(tool: "brew", args: ["cleanup", "--prune=all", "-s"]))
        // Only what lies outside the cache folder: the cache has its own "Homebrew cache" row.
        expectEqual(items[0].size, allocatedSize(of: old))
        expect((items[0].size ?? 0) > 0)
        expectEqual(items[0].owner, .process("brew"))
        expect(items[0].paths.isEmpty && !items[0].needsAdmin && items[0].defaultSelected)
    }
    test("brewWithOnlyCacheLeftoversHasNoCommandRow") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["brew"])
        let a = h.file("Library/Caches/Homebrew/linkage.json", bytes: 4000)
        h.runner.set(t.key("brew", "cleanup", "--prune=all", "-s", "-n"), stdout: "Would remove: \(a.path) (4KB)\n")
        expect(ToolItems.items(.developer, ctx).isEmpty)
    }
    test("homebrewCacheIsOneRowAlongsideBrewCleanup") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["brew"])
        h.file("Library/Caches/Homebrew/api/formula.jws.json", bytes: 30_000)
        h.file("Library/Caches/Homebrew/bootsnap/x", bytes: 5000)
        let old = h.file("opt/Cellar/wget/1.0/x", bytes: 5000).deletingLastPathComponent()
        h.file("Library/Caches/pip/http/x", bytes: 100)
        h.runner.set(t.key("brew", "cleanup", "--prune=all", "-s", "-n"), stdout: "Would remove: \(old.path) (5KB)\n")
        let items = Scanner.scan(.developer, ctx)
        let cache = items.first { $0.title == "Homebrew cache" }
        expectEqual(cache?.paths.map(\.lastPathComponent).sorted(), ["api", "bootsnap"])
        expect((cache?.size ?? 0) >= 35_000)
        expect(cache?.defaultSelected == true)
        expect(items.contains { $0.title == "Homebrew: old versions" })
        expect(items.contains { $0.paths.contains { $0.path.contains("/pip/") } })
        // Without brew the cache row is still there.
        let h2 = FakeHome(); defer { h2.cleanup() }
        h2.file("Library/Caches/Homebrew/downloads/a", bytes: 5000)
        let ctx2 = ScanContext(env: h2.env, hasFullDiskAccess: true, runner: h2.runner)
        expect(Scanner.scan(.developer, ctx2).contains { $0.title == "Homebrew cache" })
    }
    test("dockerParsesReclaimable") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["docker"])
        h.runner.set(t.key("docker", "info"))
        h.runner.set(t.key("docker", "system", "df", "--format", "{{.Type}}\t{{.Reclaimable}}"),
                     stdout: "Images\t1.2GB (40%)\nBuild Cache\t300MB\n")
        let items = ToolItems.items(.developer, ctx)
        expectEqual(items.count, 2)
        let img = items.first { $0.title == "Docker: dangling images" }
        let cache = items.first { $0.title == "Docker: build cache" }
        expectEqual(img?.size, 1_200_000_000)
        expectEqual(cache?.size, 300_000_000)
        expectEqual(img?.action, .command(tool: "docker", args: ["image", "prune", "-f"]))
        expectEqual(cache?.action, .command(tool: "docker", args: ["builder", "prune", "-f"]))
        expectEqual(ToolItems.parseDockerSize("2.5kB"), 2500)
        expectEqual(ToolItems.parseDockerSize("0B"), 0)
        expectEqual(ToolItems.parseDockerSize("junk"), nil)
    }
    test("dockerAbsentWhenDaemonDown") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["docker"])
        h.runner.set(t.key("docker", "info"), status: 1)
        h.runner.set(t.key("docker", "system", "df", "--format", "{{.Type}}\t{{.Reclaimable}}"),
                     stdout: "Images\t1GB\n")
        expect(ToolItems.items(.developer, ctx).isEmpty)
    }
    test("unavailableSimulatorsSized") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["xcrun"])
        let dead = h.file("Library/Developer/CoreSimulator/Devices/DEAD-1/data/x", bytes: 8000)
        h.file("Library/Developer/CoreSimulator/Devices/LIVE-1/data/y", bytes: 8000)
        let json = """
        {"devices":{"rt1":[{"udid":"DEAD-1","isAvailable":false},{"udid":"LIVE-1","isAvailable":true}]}}
        """
        h.runner.set(t.key("xcrun", "simctl", "list", "-j", "devices"), stdout: json)
        let items = ToolItems.items(.developer, ctx).filter { $0.title == "Unavailable simulators" }
        expectEqual(items.count, 1)
        expectEqual(items[0].action, .command(tool: "xcrun", args: ["simctl", "delete", "unavailable"]))
        expectEqual(items[0].size, allocatedSize(of: dead.deletingLastPathComponent().deletingLastPathComponent()))
        // None unavailable: no item.
        h.runner.set(t.key("xcrun", "simctl", "list", "-j", "devices"),
                     stdout: "{\"devices\":{\"rt1\":[{\"udid\":\"LIVE-1\",\"isAvailable\":true}]}}")
        expect(ToolItems.items(.developer, ctx).allSatisfy { $0.title != "Unavailable simulators" })
    }
    test("runtimeMatchingActiveSDKNotOffered") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["xcrun"])
        let ios = "com.apple.platform.iphonesimulator", tv = "com.apple.platform.appletvsimulator"
        let json = """
        {"A":{"identifier":"A","version":"18.2","platformIdentifier":"\(ios)","deletable":true,"sizeBytes":7000000000},
         "B":{"identifier":"B","version":"17.5","platformIdentifier":"\(ios)","deletable":true,"sizeBytes":6000000000},
         "C":{"identifier":"C","version":"16.0","platformIdentifier":"\(ios)","deletable":false,"sizeBytes":5000000000},
         "D":{"identifier":"D","version":"18.0","platformIdentifier":"\(tv)","deletable":true,"sizeBytes":4000000000}}
        """
        h.runner.set(t.key("xcrun", "simctl", "runtime", "list", "-j"), stdout: json)
        h.runner.set(t.key("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"), stdout: "18.2\n")
        // appletvsimulator SDK query fails (127): none of its runtimes offered.
        let items = ToolItems.items(.developer, ctx).filter { $0.title.hasPrefix("Simulator runtime") }
        expectEqual(items.count, 1)
        expectEqual(items[0].title, "Simulator runtime iOS 17.5")
        expectEqual(items[0].action, .command(tool: "xcrun", args: ["simctl", "runtime", "delete", "B"]))
        expectEqual(items[0].size, 6_000_000_000)
        expect(!items[0].defaultSelected)
    }
    test("pnpmAndGoNeedTheirFolders") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, _) = setup(h, tools: ["pnpm", "go"])
        expect(ToolItems.items(.developer, ctx).isEmpty)
        h.file("Library/pnpm/store/v3/f", bytes: 4000)
        h.file("go/pkg/mod/m/f", bytes: 4000)
        let items = ToolItems.items(.developer, ctx)
        expectEqual(Set(items.map(\.title)), ["pnpm store", "Go module cache"])
        expect(items.contains { $0.action == .command(tool: "pnpm", args: ["store", "prune"]) && $0.owner == .process("pnpm") })
        expect(items.contains { $0.action == .command(tool: "go", args: ["clean", "-modcache"]) && $0.owner == .process("go") })
    }
    test("snapshotsParsed") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["tmutil"])
        h.runner.set(t.key("tmutil", "listlocalsnapshots", "/"), stdout: """
        Snapshots for volume group containing disk /:
        com.apple.TimeMachine.2026-12-01-101010.local
        com.apple.TimeMachine.2026-12-02-111111.local
        com.apple.TimeMachine.bad;rm.local
        """)
        let items = ToolItems.items(.snapshots, ctx)
        expectEqual(items.count, 2)
        expect(items.allSatisfy { $0.needsAdmin && $0.size == nil && $0.paths.isEmpty && $0.category == .snapshots })
        expectEqual(Set(items.map(\.action)), [.deleteSnapshot(date: "2026-12-01-101010"),
                                               .deleteSnapshot(date: "2026-12-02-111111")])
        expectEqual(Set(items.map(\.title)), ["Snapshot 2026-12-01-101010", "Snapshot 2026-12-02-111111"])
    }
    test("updatesDisabledWhenPending") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, t) = setup(h, tools: ["softwareupdate"])
        h.file("Library/Updates/012-34567/pkg", bytes: 9000, in: h.root)
        h.runner.set(t.key("softwareupdate", "--list"), stdout: "Software Update Tool\n* Label: macOS 99\n")
        var items = ToolItems.items(.installers, ctx)
        expectEqual(items.count, 1)
        expectEqual(items[0].title, "macOS updates")
        expect(items[0].needsAdmin && items[0].action == .deleteContents)
        expectEqual(items[0].disabledReason, "update pending")
        expect(!items[0].defaultSelected)
        expect((items[0].size ?? 0) > 0)
        h.runner.set(t.key("softwareupdate", "--list"), stdout: "No new software available.\n")
        items = ToolItems.items(.installers, ctx)
        expectEqual(items[0].disabledReason, nil)
        expect(items[0].defaultSelected)
        // A failing check can't prove nothing is pending: disabled.
        h.runner.set(t.key("softwareupdate", "--list"), status: 1, stdout: "No new software available.\n")
        items = ToolItems.items(.installers, ctx)
        expectEqual(items[0].disabledReason, "update pending")
        expect(!items[0].defaultSelected)
    }
    test("updatesDisabledWhenSoftwareupdateMissing") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, _) = setup(h, tools: [])
        h.file("Library/Updates/012-34567/pkg", bytes: 9000, in: h.root)
        let items = ToolItems.items(.installers, ctx)
        expectEqual(items.count, 1)
        expectEqual(items.first?.disabledReason, "update pending")
        expect(items.first?.defaultSelected == false)
    }
    test("liveEnvironmentFindsSoftwareupdate") {
        let env = CleanerEnvironment.live()
        expect(env.toolSearchPaths.contains("/usr/sbin"))
        expectEqual(locateTool("softwareupdate", in: env), "/usr/sbin/softwareupdate")
    }
    test("missingToolsYieldNothing") {
        let h = FakeHome(); defer { h.cleanup() }
        let (ctx, _) = setup(h, tools: [])
        for c in CategoryID.allCases { expect(ToolItems.items(c, ctx).isEmpty, "\(c)") }
        expect(h.runner.calls.isEmpty)
    }
}
