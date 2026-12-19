import Foundation
@testable import CleanerKit

func extraCategoryTests() {
    test("xdgCacheOnePerChildHuggingFaceUnchecked") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file(".cache/uv/x", bytes: 10)
        h.file(".cache/prisma/x", bytes: 10)
        h.file(".cache/huggingface/hub/m", bytes: 10)
        let items = Catalog.items(.userCaches, ctx(h))
        let byPath = Dictionary(uniqueKeysWithValues: items.map { ($0.paths[0].lastPathComponent, $0) })
        expect(byPath["uv"] == nil, "uv is a Python cache")
        expectEqual(Catalog.items(.python, ctx(h)).first?.title, "uv cache")
        expect(byPath["prisma"]?.defaultSelected == true)
        expect(byPath["huggingface"]?.defaultSelected == false, "\(items.map(\.title))")
        expect(PathRules(env: h.env).check(h.home/".cache/uv"))
        expect(!PathRules(env: h.env).check(h.home/".cache"))
    }
    test("xdgCacheOwnerIsTheToolProcess") {
        let h = FakeHome(); defer { h.cleanup() }
        expectEqual(Ownership.owner(forPath: h.home/".cache/prisma", env: h.env), .process("prisma"))
    }
    test("extraXcodeCaches") {
        let h = FakeHome(); defer { h.cleanup() }
        for rel in ["Library/Developer/Xcode/UserData/Previews/Simulator Devices/x",
                    "Library/Developer/Xcode/DocumentationCache/v1/x",
                    "Library/Developer/XCPGDevices/D1/x",
                    "Library/Developer/XCTestDevices/D2/x"] {
            h.file(rel, bytes: 10)
        }
        let got = pathSet(Catalog.items(.xcode, ctx(h)))
        let d = h.home/"Library/Developer"
        for want in [d/"Xcode/UserData/Previews/Simulator Devices", d/"Xcode/DocumentationCache/v1",
                     d/"XCPGDevices/D1", d/"XCTestDevices/D2"] {
            expect(got.contains(p(want)), "missing \(want.path)")
        }
        // Xcode's other UserData (key bindings, themes, snippets) is never touched.
        h.file("Library/Developer/Xcode/UserData/KeyBindings/k", bytes: 10)
        expect(!pathSet(Catalog.items(.xcode, ctx(h))).contains { $0.contains("KeyBindings") })
    }
    test("androidCacheAndOldGradleWrappers") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file(".android/cache/x", bytes: 10)
        h.file(".android/avd/Pixel.avd/x", bytes: 10)
        h.file(".gradle/wrapper/dists/gradle-7.6-bin/x", bytes: 10)
        h.file(".nuget/packages/pkg/x", bytes: 10)
        let items = Catalog.items(.developer, ctx(h))
        let got = pathSet(items)
        expect(got.contains(p(h.home/".android/cache/x")))
        expect(!got.contains { $0.contains("/avd") })
        let wrapper = items.first { $0.paths.first?.lastPathComponent == "gradle-7.6-bin" }
        expect(wrapper?.defaultSelected == false)
        let nuget = items.first { $0.paths.first?.lastPathComponent == "pkg" }
        expect(nuget?.defaultSelected == false)
    }
    test("adobeMediaCache") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa", bytes: 10)
        h.file("Library/Application Support/Adobe/Common/Media Cache/db/x", bytes: 10)
        h.file("Library/Application Support/Adobe/Common/Prefs/keep", bytes: 10)
        let got = pathSet(Catalog.items(.userCaches, ctx(h)))
        let a = h.home/"Library/Application Support/Adobe/Common"
        expect(got.contains(p(a/"Media Cache Files/a.cfa")))
        expect(got.contains(p(a/"Media Cache/db")))
        expect(!got.contains { $0.contains("Prefs") })
        expectEqual(Ownership.owner(forPath: a/"Media Cache/db", env: h.env), .bundleID("com.adobe"))
        expect(RunningSet(bundleIDs: ["com.adobe.PremierePro.25"]).isRunning(.bundleID("com.adobe")))
    }
    test("condaCleanCommand") {
        let h = FakeHome(); defer { h.cleanup() }
        let (c, _) = toolSetup(h, tools: ["conda"])
        expect(ToolItems.items(.python, c).isEmpty)          // no pkgs folder yet
        h.file("miniconda3/pkgs/numpy-1.0/x", bytes: 4000)
        let items = ToolItems.items(.python, c)
        expectEqual(items.map(\.title), ["Conda package cache"])
        expectEqual(items.first?.action, .command(tool: "conda", args: ["clean", "--all", "--yes"]))
        expect((items.first?.size ?? 0) >= 4000)
    }
    test("liveToolPathsIncludeConda") {
        let paths = CleanerEnvironment.live().toolSearchPaths
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for d in ["miniconda3/bin", "anaconda3/bin", "miniforge3/bin"] {
            expect(paths.contains(home + "/" + d), d)
        }
    }
}

private func ctx(_ h: FakeHome) -> ScanContext { ScanContext(env: h.env, hasFullDiskAccess: true, runner: h.runner) }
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
