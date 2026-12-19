import Foundation
@testable import CleanerKit

/// Developer junk split into recognisable categories, one named row per cache.
func devCategoryTests() {
    test("categoryOrderAndTitles") {
        expectEqual(CategoryID.allCases, [.userCaches, .logs, .homebrew, .nodejs, .python, .xcode, .developer,
                                          .browsers, .mail, .installers, .trash, .leftovers])
        expectEqual(CategoryID.homebrew.title, "Homebrew")
        expectEqual(CategoryID.nodejs.title, "Node.js")
        expectEqual(CategoryID.python.title, "Python")
        expectEqual(CategoryID.xcode.title, "Xcode & simulators")
        expectEqual(CategoryID.developer.title, "Other developer caches")
    }
    test("devCategoryClassification") {
        let want: [(String, CategoryID?)] = [
            ("Library/Caches/Homebrew", .homebrew), ("Library/Caches/homebrew/downloads", .homebrew),
            (".npm/_cacache", .nodejs), (".npm/_npx", .nodejs), (".npm/_logs", .nodejs),
            ("Library/pnpm/store", .nodejs), ("Library/Caches/Yarn", .nodejs), (".bun/install/cache", .nodejs),
            ("Library/Caches/node-gyp", .nodejs), (".cache/node", .nodejs), (".cache/yarn", .nodejs),
            (".cache/pnpm", .nodejs),
            ("Library/Caches/pip", .python), (".cache/pip", .python), (".cache/uv", .python),
            ("Library/Caches/pypoetry", .python), (".conda/pkgs", .python),
            ("Library/Developer/Xcode/DerivedData", .xcode), ("Library/Developer/CoreSimulator/Caches", .xcode),
            ("Library/Caches/com.apple.dt.Xcode", .xcode), ("Library/Caches/com.apple.dt.instruments", .xcode),
            (".cargo/registry/cache", .developer), ("go/pkg/mod", .developer), ("Library/Caches/go-build", .developer),
            (".gradle/caches", .developer), (".m2/repository", .developer), (".nuget/packages", .developer),
            ("Library/Caches/CocoaPods", .developer), ("Library/Caches/org.carthage.CarthageKit", .developer),
            ("Library/Caches/deno", .developer), ("Library/Caches/composer", .developer),
            ("Library/Caches/JetBrains", .developer), (".android/cache", .developer),
            ("Library/Application Support/Code", .developer), ("Library/Application Support/Cursor", .developer),
            (".docker", .developer),
            (".cache/prisma", nil), ("Library/Caches/com.foo", nil), ("Library/Caches/pipx-ish", nil),
            (".npmrc", nil), ("Library/Caches/com.apple.Music", nil),
        ]
        for (rel, cat) in want { expect(Catalog.devCategory(for: rel) == cat, "\(rel) -> \(String(describing: Catalog.devCategory(for: rel)))") }
    }
    test("nodeRowsAreNamedAndGrouped") {
        let h = FakeHome(); defer { h.cleanup() }
        for rel in [".npm/_cacache/content-v2/x", ".npm/_cacache/index-v5/x", ".npm/_cacache/tmp/x",
                    ".npm/_npx/abc/x", ".npm/_logs/2026.log", "Library/Caches/Yarn/v6/x",
                    ".bun/install/cache/x", "Library/Caches/node-gyp/20/x", ".cache/node/corepack/x",
                    ".cache/yarn/x", ".cache/pnpm/x", ".cache/prisma/x"] {
            h.file(rel, bytes: 10)
        }
        let items = Catalog.items(.nodejs, ctx(h))
        let titles = Set(items.map(\.title))
        for t in ["npm cache", "npx cache", "npm logs", "Yarn cache", "Bun cache", "node-gyp cache"] {
            expect(titles.contains(t), "missing \(t) in \(titles)")
        }
        expect(!titles.contains { ["content-v2", "index-v5", "tmp"].contains($0) }, "\(titles)")
        let npm = items.first { $0.title == "npm cache" }
        expectEqual(npm.map { Set($0.paths.map(p)) },
                    Set(["content-v2", "index-v5", "tmp"].map { p(h.home/".npm/_cacache"/$0) }))
        expectEqual(items.count, 9)   // 6 + three ~/.cache rows
        // ~/.cache Node rows moved out of User caches; other tools stay there.
        let user = pathSet(Catalog.items(.userCaches, ctx(h)))
        expect(!user.contains { $0.hasSuffix("/.cache/node") || $0.hasSuffix("/.cache/yarn") || $0.hasSuffix("/.cache/pnpm") },
               "\(user)")
        expect(user.contains(p(h.home/".cache/prisma")))
        // Owners survive grouping, so open-app deferral still works.
        let scanned = Scanner.scan(.nodejs, ctx(h, running: RunningSet(processNames: ["node"])))
        let s = scanned.first { $0.title == "npm cache" }
        expectEqual(s?.owner, .process("node"))
        expectEqual(s?.waitsForQuit, true)
    }
    test("pythonRows") {
        let h = FakeHome(); defer { h.cleanup() }
        for rel in ["Library/Caches/pip/http/x", ".cache/pip/wheels/x", ".cache/uv/archive-v0/x",
                    "Library/Caches/pypoetry/cache/x"] {
            h.file(rel, bytes: 10)
        }
        let items = Catalog.items(.python, ctx(h))
        expectEqual(Set(items.map(\.title)), ["pip cache", "pip cache (~/.cache)", "uv cache", "Poetry cache"])
        let user = pathSet(Catalog.items(.userCaches, ctx(h)))
        expect(!user.contains { $0.contains("/pip") || $0.contains("/uv") || $0.contains("pypoetry") }, "\(user)")
    }
    test("xcodeRows") {
        let h = FakeHome(); defer { h.cleanup() }
        let d = "Library/Developer/"
        for rel in ["Xcode/DerivedData/A/x", "Xcode/DerivedData/B/x", "Xcode/iOS DeviceSupport/17.0/x",
                    "Xcode/watchOS DeviceSupport/10.0/x", "Xcode/Archives/2026-01-01/x", "Xcode/Products/P/x",
                    "Xcode/UserData/Previews/Simulator Devices/x", "Xcode/DocumentationCache/v1/x",
                    "XCPGDevices/D1/x", "XCTestDevices/D2/x", "CoreSimulator/Caches/dyld/x"] {
            h.file(d + rel, bytes: 10)
        }
        h.file("Library/Caches/com.apple.dt.Xcode/x", bytes: 10)
        let items = Catalog.items(.xcode, ctx(h))
        let titles = Set(items.map(\.title))
        for t in ["Derived data", "iOS device support", "watchOS device support", "Xcode archives", "SwiftUI previews",
                  "Xcode documentation cache", "Simulator caches", "Playground devices", "Test devices"] {
            expect(titles.contains(t), "missing \(t) in \(titles)")
        }
        expectEqual(items.first { $0.title == "Derived data" }?.paths.count, 2)
        expectEqual(items.first { $0.title == "Xcode archives" }?.defaultSelected, false)
        expectEqual(items.first { $0.title == "Derived data" }?.defaultSelected, true)
        expect(pathSet(items).contains(p(h.home/"Library/Caches/com.apple.dt.Xcode/x")))
    }
    test("otherDeveloperRows") {
        let h = FakeHome(); defer { h.cleanup() }
        for rel in [".cargo/registry/cache/idx/x", ".gradle/caches/8.0/x", ".gradle/wrapper/dists/gradle-7.6-bin/x",
                    ".m2/repository/org/x", ".nuget/packages/pkg/x", "Library/Caches/go-build/00/x",
                    "Library/Caches/CocoaPods/Pods/x", ".android/cache/x"] {
            h.file(rel, bytes: 10)
        }
        let items = Catalog.items(.developer, ctx(h))
        let byTitle = Dictionary(items.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
        for t in ["Cargo registry cache", "Gradle cache", "Go build cache", "CocoaPods cache", "Android build cache"] {
            expectEqual(byTitle[t]?.defaultSelected, true)
        }
        for t in ["Maven repository", "Older Gradle versions", "NuGet packages"] {
            expectEqual(byTitle[t]?.defaultSelected, false)
        }
        expectEqual(items.count, 8)
    }
    test("homebrewCategory") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Caches/Homebrew/downloads/x", bytes: 10)
        h.file("Library/Caches/Homebrew/api/y", bytes: 10)
        let items = Catalog.items(.homebrew, ctx(h))
        expectEqual(items.map(\.title), ["Homebrew cache"])
        // The api index stays: brew needs it and the Leftovers scan reads it.
        expectEqual(items.first?.paths.map(\.lastPathComponent), ["downloads"])
        expect(Catalog.items(.developer, ctx(h)).isEmpty)
    }
    test("orphanedPnpmStoreIsAPathRow") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/pnpm/store/v3/files/00/x", bytes: 4000)
        h.file("Library/pnpm/store/v10/index/y", bytes: 10)
        // pnpm not installed: the whole store is junk.
        let row = Catalog.items(.nodejs, ctx(h)).first { $0.title == "pnpm store" }
        expectEqual(row.map { Set($0.paths.map(p)) },
                    Set(["v3", "v10"].map { p(h.home/"Library/pnpm/store"/$0) }))
        expectEqual(row?.action, .deleteContents)
        expect(ToolItems.items(.nodejs, ctx(h)).isEmpty)
        // pnpm installed: only the prune command.
        let (c, _) = toolSetup(h, tools: ["pnpm"])
        expect(!Catalog.items(.nodejs, c).contains { $0.title.hasPrefix("pnpm") })
        let tools = ToolItems.items(.nodejs, c)
        expectEqual(tools.map(\.title), ["pnpm store (unused packages)"])
        expectEqual(tools.first?.action, .command(tool: "pnpm", args: ["store", "prune"]))
    }
    test("liveToolPathsIncludePnpmHome") {
        let paths = CleanerEnvironment.live().toolSearchPaths
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for d in ["Library/pnpm", ".local/share/pnpm"] { expect(paths.contains(home + "/" + d), d) }
    }
    test("toolItemsLandInTheirCategories") {
        let h = FakeHome(); defer { h.cleanup() }
        let (c, bin) = toolSetup(h, tools: ["brew", "conda", "go", "xcrun"])
        h.file("miniconda3/pkgs/numpy/x", bytes: 10)
        h.file("go/pkg/mod/m/x", bytes: 10)
        let old = h.file("Cellar/wget/1.0/x", bytes: 5000)
        h.runner.set("\(bin.path)/brew cleanup --prune=all -s -n", stdout: "Would remove: \(old.path)\n")
        h.runner.set("\(bin.path)/xcrun simctl list -j devices",
                     stdout: #"{"devices":{"r":[{"udid":"DEAD","isAvailable":false}]}}"#)
        expectEqual(ToolItems.items(.homebrew, c).map(\.title), ["Homebrew: old versions"])
        expectEqual(ToolItems.items(.python, c).map(\.title), ["Conda package cache"])
        expectEqual(ToolItems.items(.developer, c).map(\.title), ["Go module cache"])
        expectEqual(ToolItems.items(.xcode, c).map(\.title), ["Unavailable simulators"])
        for cat in CategoryID.allCases {
            expect(ToolItems.items(cat, c).allSatisfy { $0.category == cat }, "\(cat)")
        }
    }
    test("everyPathInExactlyOneCategory") {
        let h = FakeHome(); defer { h.cleanup() }
        for rel in ["Library/Caches/Homebrew/downloads/x", ".npm/_cacache/index-v5/x", ".npm/_npx/a/x",
                    ".cache/pip/x", ".cache/uv/x", ".cache/node/x", ".cache/prisma/x", "Library/Caches/pip/x",
                    "Library/Caches/Yarn/x", "Library/Caches/com.apple.dt.Xcode/x", "Library/Caches/go-build/x",
                    "Library/Caches/com.foo/x", "Library/Developer/Xcode/DerivedData/A/x",
                    "Library/Application Support/Code/CachedData/x", "Library/Application Support/Slack/Cache/x",
                    "Library/Application Support/Google/Chrome/component_crx_cache/x",
                    "Library/pnpm/store/v3/x", ".gradle/caches/x"] {
            h.file(rel, bytes: 10)
        }
        var owner: [String: CategoryID] = [:]
        for cat in CategoryID.allCases {
            for item in Scanner.scan(cat, ctx(h)) {
                expectEqual(item.category, cat)
                for u in item.paths {
                    if let prev = owner[p(u)] { expect(false, "\(u.path) in \(prev) and \(cat)") }
                    owner[p(u)] = cat
                }
            }
        }
        expectEqual(owner.count, 18)
    }
    test("chromiumComponentDownloads") {
        let h = FakeHome(); defer { h.cleanup() }
        let s = h.home/"Library/Application Support"
        for rel in ["Google/Chrome/component_crx_cache/a", "Google/Chrome/extensions_crx_cache/b",
                    "Google/Chrome/optimization_guide_model_store/c", "Google/Chrome/Default/Preferences",
                    "Thorium/Default/Cache/x", "Chromium/component_crx_cache/x"] {
            h.file("Library/Application Support/" + rel, bytes: 10)
        }
        h.file("Library/Caches/Thorium/x", bytes: 10)
        h.file("Library/Caches/Chromium/x", bytes: 10)
        let items = Catalog.items(.browsers, ctx(h))
        let got = pathSet(items)
        for rel in ["Google/Chrome/component_crx_cache", "Google/Chrome/extensions_crx_cache",
                    "Google/Chrome/optimization_guide_model_store", "Thorium/Default/Cache",
                    "Chromium/component_crx_cache"] {
            expect(got.contains(p(s/rel)), "missing \(rel)")
        }
        expect(got.contains(p(h.home/"Library/Caches/Thorium/x")))
        expect(!got.contains { $0.hasSuffix("Preferences") })
        expect(items.contains { $0.title == "Google Chrome — component downloads" }, "\(items.map(\.title))")
        expect(Catalog.items(.userCaches, ctx(h)).allSatisfy { !$0.paths.contains { $0.path.contains("Thorium") || $0.path.contains("Chromium") } })
        h.dir("Library/Application Support/Vivaldi/extensions_crx_cache")
        h.dir("Library/Application Support/Electron App")
        let rules = PathRules(env: h.env)
        for rel in ["Google/Chrome/component_crx_cache", "Vivaldi/extensions_crx_cache/x",
                    "Electron App/optimization_guide_model_store"] {
            expect(rules.check(s/rel), rel)
        }
        expectEqual(Ownership.owner(forPath: s/"Thorium/Default/Cache", env: h.env), .bundleID("org.chromium.Thorium"))
        expectEqual(Ownership.owner(forPath: s/"Chromium/component_crx_cache", env: h.env),
                    .bundleID("org.chromium.Chromium"))
    }
}

private func ctx(_ h: FakeHome, running: RunningSet = RunningSet()) -> ScanContext {
    ScanContext(env: h.env, hasFullDiskAccess: true, running: running, runner: h.runner)
}
private func p(_ u: URL) -> String { u.standardizedFileURL.path }
private func pathSet(_ items: [CleanItem]) -> Set<String> { Set(items.flatMap { $0.paths.map(p) }) }
private func toolSetup(_ h: FakeHome, tools: [String]) -> (ScanContext, URL) {
    let bin = h.dir("bin", in: h.base)
    for n in tools {
        let u = bin / n
        FileManager.default.createFile(atPath: u.path, contents: Data("#!/bin/sh\n".utf8))
        chmod(u.path, 0o755)
    }
    var env = h.env
    env.toolSearchPaths = [bin.path]
    return (ScanContext(env: env, hasFullDiskAccess: true, runner: h.runner), bin)
}
