import Foundation
@testable import CleanerKit

private let installerPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Resources/install-admin-helper.sh").path

/// Runs the installer as a normal user with its destinations redirected into `base`.
private func runInstaller(_ args: [String], base: URL, visudoOK: Bool = true) -> (status: Int32, stderr: String) {
    let visudo = base / "visudo-stub"
    FileManager.default.createFile(atPath: visudo.path,
                                   contents: Data("#!/bin/bash\nexit \(visudoOK ? 0 : 1)\n".utf8))
    chmod(visudo.path, 0o755)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = ["-p", installerPath] + args
    p.environment = ["PATH": "/usr/bin:/bin", "HELPER_DIR": (base / "helper").path,
                     "SUDOERS_DIR": (base / "sudoers.d").path, "VISUDO": visudo.path]
    let err = Pipe()
    p.standardError = err
    p.standardOutput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "\(error)") }
    let data = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

private func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }

/// Records which route HelperAdminRunner took.
private final class Routes: @unchecked Sendable {
    var sudo: [String] = [], osascript: [(script: String, manifest: String, install: Bool)] = []
    var sudoStatus: Int32 = 0
    var osascriptResult: AdminResult = .ok
}

private func helperRunner(_ r: Routes, current: Bool) -> HelperAdminRunner {
    HelperAdminRunner(installer: "/x/install-admin-helper.sh", user: "alice",
                      isCurrent: { current },
                      runSudo: { manifest in r.sudo.append(manifest); return r.sudoStatus },
                      runOsascript: { script, manifest, install in
                          r.osascript.append((script, manifest, install)); return r.osascriptResult })
}

func adminHelperTests() {
    guard getuid() != 0 else { print("  skip: admin helper tests never run as root"); return }

    test("installerInstallsHelperAndSudoersRule") {
        let h = FakeHome(); defer { h.cleanup() }
        let src = h.file("src/clean-admin.sh", bytes: 0)
        try "#!/bin/bash -p\necho hi\n".write(to: src, atomically: true, encoding: .utf8)
        let r = runInstaller(["install", src.path, "alice"], base: h.base)
        expectEqual(r.status, 0)
        let helper = h.base / "helper/com.local.elements.clean-admin.sh"
        let rule = h.base / "sudoers.d/com.local.elements"
        expectEqual(try? String(contentsOf: helper, encoding: .utf8), "#!/bin/bash -p\necho hi\n")
        expectEqual(try? String(contentsOf: rule, encoding: .utf8),
                    "alice ALL=(root) NOPASSWD: \(helper.path)\n")
        var st = stat()
        expect(lstat(rule.path, &st) == 0 && st.st_mode & 0o777 == 0o440)
        expect(lstat(helper.path, &st) == 0 && st.st_mode & 0o777 == 0o755)
    }
    test("installerRejectsBadUserNameAndWritesNothing") {
        let h = FakeHome(); defer { h.cleanup() }
        let src = h.file("src/clean-admin.sh", bytes: 4)
        for bad in ["a b", "ALL", "a\nb", "", "root,x", "%admin"] {
            let r = runInstaller(["install", src.path, bad], base: h.base)
            expect(r.status != 0, "accepted \(bad)")
        }
        expect(!exists(h.base / "sudoers.d/com.local.elements"))
    }
    test("installerKeepsNoRuleWhenVisudoRejectsIt") {
        let h = FakeHome(); defer { h.cleanup() }
        let src = h.file("src/clean-admin.sh", bytes: 4)
        let r = runInstaller(["install", src.path, "alice"], base: h.base, visudoOK: false)
        expect(r.status != 0)
        expect(!exists(h.base / "sudoers.d/com.local.elements"))
    }
    test("installerUninstallRemovesBoth") {
        let h = FakeHome(); defer { h.cleanup() }
        let src = h.file("src/clean-admin.sh", bytes: 4)
        _ = runInstaller(["install", src.path, "alice"], base: h.base)
        let r = runInstaller(["uninstall"], base: h.base)
        expectEqual(r.status, 0)
        expect(!exists(h.base / "sudoers.d/com.local.elements"))
        expect(!exists(h.base / "helper/com.local.elements.clean-admin.sh"))
    }

    test("helperRunnerUsesSudoWhenCurrentAndNoSnapshots") {
        let h = FakeHome(); defer { h.cleanup() }
        let m = h.file("m.txt", bytes: 0)
        try "rm\t/Library/Caches/x\n".write(to: m, atomically: true, encoding: .utf8)
        let r = Routes()
        expectEqual(helperRunner(r, current: true).run(scriptPath: "/b/clean-admin.sh", manifestPath: m.path), .ok)
        expectEqual(r.sudo, [m.path])
        expectEqual(r.osascript.count, 0)
    }
    test("helperRunnerUsesPasswordForSnapshots") {
        let h = FakeHome(); defer { h.cleanup() }
        let m = h.file("m.txt", bytes: 0)
        try "rm\t/Library/Caches/x\nsnapshot\t2026-12-01-101010\n".write(to: m, atomically: true, encoding: .utf8)
        let r = Routes()
        _ = helperRunner(r, current: true).run(scriptPath: "/b/clean-admin.sh", manifestPath: m.path)
        expectEqual(r.sudo, [])
        expectEqual(r.osascript.count, 1)
        expectEqual(r.osascript.first?.install, false)   // already set up: no reinstall
    }
    test("helperRunnerInstallsOnFirstUse") {
        let h = FakeHome(); defer { h.cleanup() }
        let m = h.file("m.txt", bytes: 0)
        try "rm\t/Library/Caches/x\n".write(to: m, atomically: true, encoding: .utf8)
        let r = Routes()
        _ = helperRunner(r, current: false).run(scriptPath: "/b/clean-admin.sh", manifestPath: m.path)
        expectEqual(r.sudo, [])
        expectEqual(r.osascript.map(\.install), [true])
        expectEqual(r.osascript.first?.script, "/b/clean-admin.sh")
    }
    test("helperRunnerFallsBackToPasswordWhenSudoFails") {
        let h = FakeHome(); defer { h.cleanup() }
        let m = h.file("m.txt", bytes: 0)
        try "rm\t/Library/Caches/x\n".write(to: m, atomically: true, encoding: .utf8)
        let r = Routes()
        r.sudoStatus = 1
        expectEqual(helperRunner(r, current: true).run(scriptPath: "/b/clean-admin.sh", manifestPath: m.path), .ok)
        expectEqual(r.sudo.count, 1)
        expectEqual(r.osascript.map(\.install), [true])
    }
    test("osascriptInstallArgumentsPassEverythingAsArgv") {
        let args = OsascriptAdminRunner.arguments(scriptPath: "/A pp/c.sh", manifestPath: "/t/m.txt",
                                                  installerPath: "/A pp/i.sh", user: "o'neil")
        expectEqual(Array(args.suffix(4)), ["/A pp/c.sh", "/t/m.txt", "/A pp/i.sh", "o'neil"])
        expect(args[3].contains("\"/bin/bash -p \" & quoted form of item 3 of argv & \" install \" & quoted form of item 1 of argv & \" \" & quoted form of item 4 of argv"),
               args[3])
        expect(args[3].hasSuffix("with administrator privileges"))
    }
}
