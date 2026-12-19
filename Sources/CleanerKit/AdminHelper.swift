import Foundation

/// The one-time setup for passwordless cleaning: a root-owned copy of clean-admin.sh plus a sudoers
/// rule allowing exactly that file (Resources/install-admin-helper.sh does both).
public enum AdminHelper {
    public static let helperPath = "/Library/PrivilegedHelperTools/com.local.elements.clean-admin.sh"

    /// Set up and matching the app's own script (an app update with a changed script needs a re-setup).
    public static func isCurrent(bundledScript: URL) -> Bool {
        guard let installed = FileManager.default.contents(atPath: helperPath),
              let bundled = FileManager.default.contents(atPath: bundledScript.path),
              installed == bundled else { return false }
        return sudoAllowed()
    }

    /// Installed at all (the sudoers rule lets this user run the helper without a password).
    public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: helperPath) && sudoAllowed()
    }

    /// `sudo -n -l <helper>` exits 0 only when it may run without a password.
    static func sudoAllowed() -> Bool { runSudo(["-n", "-l", helperPath]) == 0 }

    /// Runs the helper as root without a password; non-zero if that isn't allowed.
    public static func runHelper(manifestPath: String) -> Int32 { runSudo(["-n", helperPath, manifestPath]) }

    /// Removes the helper and the rule (one password prompt).
    public static func uninstall(installer: URL) -> AdminResult {
        OsascriptAdminRunner().run(arguments: [
            "-e", "on run argv",
            "-e", "do shell script \"/bin/bash -p \" & quoted form of item 1 of argv & \" uninstall\" with administrator privileges",
            "-e", "end run",
            installer.path,
        ])
    }

    private static func runSudo(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = args
        p.environment = OsascriptAdminRunner.environment
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

/// Picks the admin route per clean: passwordless sudo when the setup is current and there are no
/// Time Machine snapshots; otherwise one password prompt, which also does the setup if needed.
public struct HelperAdminRunner: AdminRunner {
    let installer: String
    let user: String
    let isCurrent: @Sendable () -> Bool
    let runSudo: @Sendable (_ manifest: String) -> Int32
    let runOsascript: @Sendable (_ script: String, _ manifest: String, _ install: Bool) -> AdminResult

    init(installer: String, user: String,
         isCurrent: @escaping @Sendable () -> Bool,
         runSudo: @escaping @Sendable (String) -> Int32,
         runOsascript: @escaping @Sendable (String, String, Bool) -> AdminResult) {
        self.installer = installer
        self.user = user
        self.isCurrent = isCurrent
        self.runSudo = runSudo
        self.runOsascript = runOsascript
    }

    /// The real runner. `bundledScript` is the app's clean-admin.sh, `installer` its install-admin-helper.sh.
    public init(bundledScript: URL, installer: URL, user: String = NSUserName()) {
        let installerPath = installer.path, userName = user
        self.init(installer: installerPath, user: userName,
                  isCurrent: { AdminHelper.isCurrent(bundledScript: bundledScript) },
                  runSudo: { AdminHelper.runHelper(manifestPath: $0) },
                  runOsascript: { script, manifest, install in
                      let osa = OsascriptAdminRunner()
                      return install
                          ? osa.run(arguments: OsascriptAdminRunner.arguments(
                              scriptPath: script, manifestPath: manifest, installerPath: installerPath, user: userName))
                          : osa.run(scriptPath: script, manifestPath: manifest)
                  })
    }

    public func run(scriptPath: String, manifestPath: String) -> AdminResult {
        let manifest = (try? String(contentsOfFile: manifestPath, encoding: .utf8)) ?? ""
        let hasSnapshots = manifest.split(separator: "\n").contains { $0.hasPrefix("snapshot\t") }
        let current = isCurrent()
        if current && !hasSnapshots && runSudo(manifestPath) == 0 { return .ok }
        // Password route. Set up (or repair) passwordless cleaning in the same prompt, unless it's
        // already current and only snapshots forced the prompt.
        return runOsascript(scriptPath, manifestPath, !(current && hasSnapshots))
    }
}
