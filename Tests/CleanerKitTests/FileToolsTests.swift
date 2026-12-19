import Foundation
@testable import CleanerKit

private func write(_ url: URL, _ data: Data) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url)
}

private func setDates(_ url: URL, _ date: Date) {
    try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    var v = URLResourceValues()
    v.contentAccessDate = date
    var u = url
    try? u.setResourceValues(v)
}

func fileToolsTests() {
    test("duplicatesGroupIdenticalFilesOnly") {
        let h = FakeHome()
        let a = Data(repeating: 7, count: 300_000), b = Data(repeating: 8, count: 300_000)
        write(h.home / "Downloads/a1.bin", a)
        write(h.home / "Documents/a2.bin", a)
        write(h.home / "Downloads/b.bin", b)                // same size, different contents
        write(h.home / "Downloads/small1", Data(repeating: 1, count: 10))
        write(h.home / "Downloads/small2", Data(repeating: 1, count: 10))
        write(h.home / "Downloads/.hidden", a)               // hidden: skipped
        try? FileManager.default.linkItem(at: h.home / "Downloads/a1.bin", to: h.home / "Desktop/a1-link.bin")
        let groups = FileFinder.duplicates(roots: FileFinder.defaultRoots(home: h.home), minSize: 1000)
        expectEqual(groups.count, 1)
        expectEqual(Set(groups.first?.map(\.url.lastPathComponent) ?? []), ["a1.bin", "a2.bin"])
    }
    test("duplicatesSkipPackages") {
        let h = FakeHome()
        let a = Data(repeating: 3, count: 50_000)
        write(h.home / "Documents/x.bin", a)
        write(h.home / "Documents/Thing.app/Contents/x.bin", a)
        expect(FileFinder.duplicates(roots: [h.home / "Documents"], minSize: 1000).isEmpty)
    }
    test("largeAndOld") {
        let h = FakeHome()
        let now = Date()
        write(h.home / "Downloads/big.bin", Data(count: 3_000_000))
        write(h.home / "Downloads/old.bin", Data(count: 200_000))
        write(h.home / "Downloads/oldtiny.bin", Data(count: 10))
        write(h.home / "Downloads/new.bin", Data(count: 200_000))
        setDates(h.home / "Downloads/old.bin", now.addingTimeInterval(-400 * 86_400))
        setDates(h.home / "Downloads/oldtiny.bin", now.addingTimeInterval(-400 * 86_400))
        let found = FileFinder.largeAndOld(roots: [h.home / "Downloads"], largeSize: 2_000_000,
                                           oldMinSize: 100_000, now: now).map(\.url.lastPathComponent)
        expectEqual(found, ["big.bin", "old.bin"])
    }
    test("uninstallerFindsOwnFilesOnly") {
        let h = FakeHome()
        let lib = h.home / "Library"
        for p in ["Application Support/com.vendor.tool/x", "Caches/com.vendor.tool/y", "Application Support/Tool/z",
                  "Containers/com.vendor.tool/c", "Group Containers/ABCDE12345.com.vendor.tool/g",
                  "Saved Application State/com.vendor.tool.savedState/s", "Application Support/com.vendor.toolkit/k",
                  "Application Support/Other/o", "Group Containers/group.com.apple.notes/n"] {
            write(lib / p, Data([1]))
        }
        write(lib / "Preferences/com.vendor.tool.plist", Data([1]))
        write(lib / "Preferences/com.vendor.toolkit.plist", Data([1]))
        write(lib / "Preferences/ByHost/com.vendor.tool.1234.plist", Data([1]))
        write(lib / "LaunchAgents/com.vendor.tool.helper.plist", Data([1]))
        let found = Set(AppUninstaller.relatedFiles(bundleID: "com.vendor.tool", names: ["Tool", "ab"], env: h.env)
            .map { $0.path.replacingOccurrences(of: lib.path + "/", with: "") })
        expectEqual(found, ["Application Support/com.vendor.tool", "Caches/com.vendor.tool", "Application Support/Tool",
                            "Containers/com.vendor.tool", "Group Containers/ABCDE12345.com.vendor.tool",
                            "Saved Application State/com.vendor.tool.savedState", "Preferences/com.vendor.tool.plist",
                            "Preferences/ByHost/com.vendor.tool.1234.plist", "LaunchAgents/com.vendor.tool.helper.plist"])
    }
    test("uninstallerRefusesAppleAndSystemApps") {
        let h = FakeHome()
        expect(AppUninstaller.refusal(app: URL(fileURLWithPath: "/System/Applications/Notes.app"), env: h.env) != nil)
        expect(AppUninstaller.refusal(app: URL(fileURLWithPath: "/Applications/Safari.app"), env: h.env) != nil)
        expect(AppUninstaller.refusal(app: h.home / "notes.txt", env: h.env) != nil)
        let app = h.home / "Applications/Tool.app"
        write(app / "Contents/Info.plist", try! PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.vendor.tool", "CFBundleName": "Tool"], format: .xml, options: 0))
        expectEqual(AppUninstaller.refusal(app: app, env: h.env), nil)
        expectEqual(AppUninstaller.identity(of: app)?.id, "com.vendor.tool")
    }
}
