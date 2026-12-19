import Foundation
import CleanerKit

func removedAppsTests() {
    // MARK: Index parsing

    test("caskIndexParsesCombinedFormat") {
        let line = """
        {"metadata":{"x":1},"formulae":{},"casks":{"zed":{"names":["Zed"],"raw_artifacts":[[":uninstall",{":quit":"dev.zed.Zed"}],[":app",["Zed.app"]],[":binary",["$APPDIR/Zed.app/Contents/MacOS/cli"],{":target":"zed"}],[":zap",{":trash":["~/.config/zed","~/Library/Application Support/Zed"],":rmdir":"~/x"}]]},"office":{"names":["Office"],"raw_artifacts":[[":pkg",["Office.pkg"]],[":uninstall",{":pkgutil":"com.microsoft.*"}],[":zap",{":delete":"~/Library/Containers/com.microsoft.Word"}]]},"karabiner":{"names":["K"],"raw_artifacts":[[":uninstall",{":quit":"org.pqrs.K",":signal":[["TERM","org.pqrs.Menu"]],":script":{":sudo":true}}],[":app",[{"target":"K.app"}]]]}}}
        """
        let data = Data(("{\"protected\":\"x\"}\n" + line + "\n").utf8)
        let records = CaskIndex.parse(data) ?? []
        expectEqual(records.map(\.token), ["karabiner", "office", "zed"])
        let zed = records.first { $0.token == "zed" }
        expectEqual(zed?.names, ["Zed"])
        expectEqual(zed?.apps, ["Zed.app"])
        expectEqual(zed?.binaries, ["zed"])
        expectEqual(zed?.bundleIDs, ["dev.zed.Zed"])
        expectEqual(zed?.zap, ["~/.config/zed", "~/Library/Application Support/Zed"])
        expectEqual(zed?.packageInstall, false)
        expectEqual(zed?.simpleUninstall, true)
        let office = records.first { $0.token == "office" }
        expectEqual(office?.packageInstall, true)
        expectEqual(office?.zap, ["~/Library/Containers/com.microsoft.Word"])
        let k = records.first { $0.token == "karabiner" }
        expectEqual(k?.simpleUninstall, false)
        expectEqual(k?.apps, ["K.app"])
        expectEqual(Set(k?.bundleIDs ?? []), ["org.pqrs.K", "org.pqrs.Menu"])
    }
    test("caskIndexParsesOlderFormat") {
        let payload = #"[{"token":"vlc","name":["VLC"],"artifacts":[{"app":["VLC.app"]},{"zap":[{"trash":["~/Library/Application Support/org.videolan.vlc"]}]}]}]"#
        let doc = try! JSONSerialization.data(withJSONObject: ["payload": payload, "signatures": []])
        let records = CaskIndex.parse(doc) ?? []
        expectEqual(records.map(\.token), ["vlc"])
        expectEqual(records.first?.apps, ["VLC.app"])
        expectEqual(records.first?.zap, ["~/Library/Application Support/org.videolan.vlc"])
        expectEqual(CaskIndex.parse(Data("not json".utf8)), nil)
    }
    test("caskIndexLoadsFromHomebrewCache") {
        let h = FakeHome(); defer { h.cleanup() }
        expectEqual(CaskIndex.load(home: h.home), nil)
        let line = #"{"casks":{"a":{"names":["A"],"raw_artifacts":[[":app",["A.app"]]]}}}"#
        h.file("Library/Caches/Homebrew/api/internal/packages.arm64_x.jws.json.payload", bytes: 0)
        FileManager.default.createFile(atPath: (h.home/"Library/Caches/Homebrew/api/internal/packages.arm64_x.jws.json.payload").path,
                                       contents: Data(line.utf8))
        expectEqual(CaskIndex.load(home: h.home)?.map(\.token), ["a"])
    }
    test("nameTokensSplitWords") {
        expectEqual(nameTokens("ClipGrab"), ["clip", "grab"])
        expectEqual(nameTokens("Stacher7"), ["stacher"])
        expectEqual(nameTokens("Antivirus for Mac"), ["antivirus", "for", "mac"])
        expectEqual(nameTokens(".stacher"), ["stacher"])
        expectEqual(nameTokens("com.google.Chrome"), ["com", "google", "chrome"])
        expectEqual(nameTokens("ab"), [])
    }

    // MARK: Matching

    test("removedAppFoundWithAllItsFiles") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Zed/db", bytes: 5000)
        h.file("Library/Preferences/dev.zed.Zed.plist", bytes: 10)
        h.file(".config/zed/settings.json", bytes: 10)
        h.file("Library/Application Support/com.apple.sharedfilelist/x/dev.zed.zed.sfl4", bytes: 10)
        let zed = CaskRecord(token: "zed", names: ["Zed"], apps: ["Zed.app"], zap: [
            "~/.config/zed", "~/Library/Application Support/Zed", "~/Library/Preferences/dev.zed.Zed*.plist",
            "~/Library/Application Support/com.apple.sharedfilelist/x/dev.zed.zed.sfl*", "~/Library/Logs/Zed",
        ])
        let found = find(h, [zed])
        expectEqual(found.map(\.title), ["Zed"])
        expectEqual(found.first?.paths.map { rel(h, $0) },
                    [".config/zed", "Library/Application Support/Zed", "Library/Preferences/dev.zed.Zed.plist"])
        expectEqual(found.first?.staleRecord, false)
    }
    test("installedOrRunningAppIsNotRemoved") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Zed/db", bytes: 10)
        let zed = CaskRecord(token: "zed", names: ["Zed"], apps: ["Zed.app"], binaries: ["zed"],
                             bundleIDs: ["dev.zed.Zed"], zap: ["~/Library/Application Support/Zed"])
        expect(find(h, [zed], inventory: AppInventory(appNames: ["zed.app"])).isEmpty, "app installed")
        expect(find(h, [zed], tools: ["zed"]).isEmpty, "command installed")
        expect(find(h, [zed], inventory: AppInventory(ids: ["dev.zed.Zed.helper"])).isEmpty, "id installed")
        expect(find(h, [zed], running: RunningSet(processNames: ["Zed"])).isEmpty, "running")
        expectEqual(find(h, [zed]).count, 1)
    }
    test("noEvidenceMeansNeverInstalledHere") {
        // ~/.copilot exists, but nothing of the GitHub Copilot app does: another tool's folder.
        let h = FakeHome(); defer { h.cleanup() }
        h.file(".copilot/config.json", bytes: 10)
        h.file("Library/Caches/copilot/x", bytes: 10)
        let app = CaskRecord(token: "github-copilot-app", names: ["GitHub Copilot"], apps: ["GitHub Copilot.app"],
                             zap: ["~/.copilot", "~/Library/Caches/copilot", "~/Library/Preferences/com.github.githubapp.plist"])
        expect(find(h, [app]).isEmpty)
    }
    test("installedCaskProtectsSharedPaths") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Google/Chrome/Default/x", bytes: 10)
        h.file("Library/Preferences/com.google.Chrome.plist", bytes: 10)
        h.file("Library/Application Support/com.google.Chrome.beta/x", bytes: 10)
        let chrome = CaskRecord(token: "google-chrome", names: ["Google Chrome"], apps: ["Google Chrome.app"],
                                zap: ["~/Library/Application Support/Google/Chrome", "~/Library/Preferences/com.google.Chrome.plist"])
        let beta = CaskRecord(token: "google-chrome@beta", names: ["Chrome Beta"], apps: ["Google Chrome Beta.app"],
                              zap: ["~/Library/Application Support/Google", "~/Library/Preferences/com.google.Chrome.plist",
                                    "~/Library/Application Support/com.google.Chrome.beta"])
        let inv = AppInventory(appNames: ["google chrome.app"])
        let found = find(h, [chrome, beta], inventory: inv)
        // Only the beta's own folder: the shared Google folder and Chrome's preferences stay.
        expectEqual(found.flatMap { $0.paths.map { rel(h, $0) } }, ["Library/Application Support/com.google.Chrome.beta"])
    }
    test("packageCaskWithDataProtectsItsPaths") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Containers/com.microsoft.Word/x", bytes: 10)
        let word = CaskRecord(token: "microsoft-word", names: ["Word"], zap: ["~/Library/Containers/com.microsoft.Word"],
                              packageInstall: true)
        let other = CaskRecord(token: "ms-gone", names: ["Gone"], apps: ["Gone.app"],
                               zap: ["~/Library/Containers/com.microsoft.Word", "~/Library/Application Support/Gone"])
        h.file("Library/Application Support/Gone/x", bytes: 10)
        let found = find(h, [word, other])
        expectEqual(found.flatMap { $0.paths.map { rel(h, $0) } }, ["Library/Application Support/Gone"])
        // An uninstalled app-less cask with no data here protects nothing.
        let choosy = CaskRecord(token: "choosy", names: ["Choosy"], zap: ["~/Library/Application Support/Gone/x"])
        expectEqual(find(h, [choosy, other]).count, 1)
    }
    test("recentlyUsedHomeFoldersStay") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/RS/x", bytes: 10)
        h.file(".rscode/x", bytes: 10)
        h.file(".ssh/id", bytes: 10)
        let r = CaskRecord(token: "rs", names: ["RS"], apps: ["RS.app"],
                           zap: ["~/Library/Application Support/RS", "~/.rscode", "~/.ssh"])
        expectEqual(find(h, [r], now: Date()).first?.paths.map { rel(h, $0) }, ["Library/Application Support/RS"])
        expectEqual(find(h, [r]).first?.paths.map { rel(h, $0) }, [".rscode", "Library/Application Support/RS"])
    }
    test("ownedByInstalledAppStays") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Gone/x", bytes: 10)
        h.file("Library/HTTPStorages/com.foo.app/x", bytes: 10)
        let r = CaskRecord(token: "gone", names: ["Gone"], apps: ["Gone.app"],
                           zap: ["~/Library/Application Support/Gone", "~/Library/HTTPStorages/com.foo.app"])
        let found = find(h, [r], inventory: AppInventory(ids: ["com.foo.app"]))
        expectEqual(found.first?.paths.map { rel(h, $0) }, ["Library/Application Support/Gone"])
    }
    test("eachPathOfferedOnce") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Firefox/x", bytes: 10)
        h.file("Library/Caches/Firefox/x", bytes: 10)
        let ff = CaskRecord(token: "firefox", names: ["Mozilla Firefox"], apps: ["Firefox.app"],
                            zap: ["~/Library/Application Support/Firefox", "~/Library/Caches/Firefox"])
        let beta = CaskRecord(token: "firefox@beta", names: ["Mozilla Firefox Beta"], apps: ["Firefox Beta.app"],
                              zap: ["~/Library/Application Support/Firefox", "~/Library/Caches/Firefox"])
        let found = find(h, [beta, ff])
        expectEqual(found.map(\.token), ["firefox"])
        expectEqual(found.first?.paths.count, 2)
    }
    test("staleHomebrewRecord") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/com.lujjjh.LinearMouse/x", bytes: 10)
        let lm = CaskRecord(token: "linearmouse", names: ["LinearMouse"], apps: ["LinearMouse.app"],
                            zap: ["~/Library/Application Support/com.lujjjh.LinearMouse"])
        let gone = CaskRecord(token: "nofiles", names: ["NoFiles"], apps: ["NoFiles.app"])
        let sudo = CaskRecord(token: "needsadmin", names: ["Admin"], apps: ["Admin.app"], simpleUninstall: false)
        let found = find(h, [lm, gone, sudo], caskroom: ["linearmouse", "nofiles", "needsadmin"])
        expectEqual(found.map(\.token), ["linearmouse", "nofiles"])
        expect(found.allSatisfy(\.staleRecord))
        expectEqual(found.last?.paths, [])
    }

    // MARK: Catalog integration

    test("leftoversCategoryOffersRemovedAppsTicked") {
        let h = FakeHome(); defer { h.cleanup() }
        h.file("Library/Application Support/Zed/db", bytes: 5000)
        h.file("Library/Preferences/dev.zed.Zed.plist", bytes: 10)
        h.dir("root/opt/homebrew/Caskroom/zed/1.0", in: h.base)
        let zed = CaskRecord(token: "zed", names: ["Zed"], apps: ["Zed.app"],
                             zap: ["~/Library/Application Support/Zed", "~/Library/Preferences/dev.zed.Zed.plist"])
        let items = Catalog.items(.leftovers, lctx2(h, casks: [zed]))
        let row = items.first { $0.title == "Zed" }
        expectEqual(row?.action, .trash)
        expectEqual(row?.defaultSelected, true)
        expectEqual(row?.paths.count, 2)
        let brew = items.first { $0.title == "Zed — Homebrew still lists it" }
        expectEqual(brew?.action, .command(tool: "brew", args: ["uninstall", "--cask", "--force", "zed"]))
        // The bundle-id tier doesn't list the plist a second time.
        expectEqual(items.filter { $0.paths.contains { $0.lastPathComponent == "dev.zed.Zed.plist" } }.count, 1)
    }
    test("unconfirmedAppFoldersUnticked") {
        let h = FakeHome(); defer { h.cleanup() }
        let s = "Library/Application Support/"
        h.file(s + "Stacher7/x", bytes: 10)
        h.file(".stacher/bin/x", bytes: 10)
        h.file(s + "Antivirus for Mac/x", bytes: 10)
        h.file(s + "Ferry/x", bytes: 10)             // installed app
        h.file(s + "vitest/x", bytes: 10)            // lowercase: a tool's data, not an app's
        h.file(s + "Microsoft Helper/x", bytes: 10)  // shares a word with an installed app
        h.file(s + "CrashReporter/x", bytes: 10)     // Apple's
        h.file(s + "Elements/x", bytes: 10)          // ours
        let inv = AppInventory(appNames: ["ferry.app", "microsoft word.app"], tokens: ["ferry", "microsoft", "word"])
        let items = Catalog.items(.leftovers, lctx2(h, casks: [], inventory: inv))
        expectEqual(items.map(\.title).sorted(), ["Antivirus for Mac — not sure, check first",
                                                  "Stacher7 — not sure, check first"])
        expect(items.allSatisfy { !$0.defaultSelected && $0.action == .trash })
        let stacher = items.first { $0.title.hasPrefix("Stacher7") }
        expectEqual(stacher?.paths.map { rel(h, $0) }, ["Library/Application Support/Stacher7", ".stacher"])
        // Touched this week: kept.
        expect(Catalog.items(.leftovers, lctx2(h, casks: [], inventory: inv, now: Date())).isEmpty)
    }
}

// MARK: - Helpers

private func find(_ h: FakeHome, _ records: [CaskRecord], inventory: AppInventory = AppInventory(),
                  tools: Set<String> = [], caskroom: Set<String> = [], running: RunningSet = RunningSet(),
                  now: Date = Date().addingTimeInterval(60 * 86400)) -> [RemovedApp] {
    let ctx = ScanContext(env: h.env, hasFullDiskAccess: true, running: running, installedApps: inventory,
                          runner: h.runner, now: now)
    return RemovedApps.find(records: records, inventory: inventory, keepIDs: [], tools: tools, caskroom: caskroom,
                            ctx: ctx, rules: PathRules(env: h.env))
}

private func lctx2(_ h: FakeHome, casks: [CaskRecord], inventory: AppInventory = AppInventory(ids: ["com.x.y"]),
                   now: Date = Date().addingTimeInterval(60 * 86400)) -> ScanContext {
    ScanContext(env: h.env, hasFullDiskAccess: true, installedApps: inventory, casks: casks, runner: h.runner, now: now)
}

/// Path relative to the fake home (realpath'd forms accepted).
private func rel(_ h: FakeHome, _ url: URL) -> String {
    let p = url.standardizedFileURL.path
    for base in [h.home.standardizedFileURL.path, "/private" + h.home.standardizedFileURL.path] where p.hasPrefix(base + "/") {
        return String(p.dropFirst(base.count + 1))
    }
    return p
}
