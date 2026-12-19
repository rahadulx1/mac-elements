import Foundation
import Darwin

public struct CleanReport: Sendable {
    /// Sum of sizes of items that succeeded (+ volume delta for snapshots, filled by the app).
    public var freedBytes: UInt64
    /// `item` is the item's title.
    public var skipped: [(item: String, reason: String)]
    public var adminCancelled: Bool
    /// Items whose app was open: not touched; clean them once it quits.
    public var deferred: [CleanItem] = []
    /// The memory purge ran.
    public var memoryPurged = false
    /// Dry run only: one line per action that would have been taken ("Remove /path", "Run brew …").
    public var preview: [String]
    /// Dry run only: sum of the sizes of the items in `preview`.
    public var previewBytes: UInt64

    public init(freedBytes: UInt64 = 0, skipped: [(item: String, reason: String)] = [], adminCancelled: Bool = false,
                preview: [String] = [], previewBytes: UInt64 = 0) {
        self.freedBytes = freedBytes
        self.skipped = skipped
        self.adminCancelled = adminCancelled
        self.preview = preview
        self.previewBytes = previewBytes
    }
}

/// Reported while cleaning: before each item, once before the admin step, and once at the end
/// (`current` empty, `done == total`).
public struct CleanProgress: Sendable, Equatable {
    public var done: Int
    public var total: Int
    /// Title of the item being cleaned now.
    public var current: String
    public var freedBytes: UInt64
    /// True while the one admin step runs (macOS shows its password prompt then).
    public var waitingForPassword: Bool

    public init(done: Int, total: Int, current: String, freedBytes: UInt64, waitingForPassword: Bool = false) {
        self.done = done
        self.total = total
        self.current = current
        self.freedBytes = freedBytes
        self.waitingForPassword = waitingForPassword
    }
}

public enum AdminResult: Equatable, Sendable { case ok, cancelled, failed(String) }

public protocol AdminRunner: Sendable {
    /// Runs clean-admin.sh with the manifest path as root. Returns .ok, .cancelled (osascript error -128), or .failed(message).
    func run(scriptPath: String, manifestPath: String) -> AdminResult
}

/// Runs `clean-admin.sh` as root (`/bin/bash -p`, minimal environment) through one
/// `osascript … with administrator privileges` call.
/// Both paths travel as osascript arguments (`on run argv` + `quoted form of`); nothing is
/// interpolated into the AppleScript or the shell command.
public struct OsascriptAdminRunner: AdminRunner {
    /// Seconds before osascript is terminated. Never under 10 minutes (snapshot deletes are slow).
    public var timeout: TimeInterval

    public init(timeout: TimeInterval = 1800) { self.timeout = max(timeout, 600) }

    /// The whole environment osascript (and so the root shell) gets.
    public static let environment: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]

    public static func arguments(scriptPath: String, manifestPath: String) -> [String] {
        ["-e", "on run argv",
         "-e", "do shell script \"/bin/bash -p \" & quoted form of item 1 of argv & \" \" & quoted form of item 2 of argv with administrator privileges",
         "-e", "end run",
         scriptPath, manifestPath]
    }

    /// Same prompt, but first runs the one-time setup (`installer install <script> <user>`) so later
    /// cleans need no password. Everything still travels as argv.
    public static func arguments(scriptPath: String, manifestPath: String, installerPath: String, user: String) -> [String] {
        ["-e", "on run argv",
         "-e", "do shell script \"/bin/bash -p \" & quoted form of item 3 of argv & \" install \" & quoted form of item 1 of argv & \" \" & quoted form of item 4 of argv & \"; /bin/bash -p \" & quoted form of item 1 of argv & \" \" & quoted form of item 2 of argv with administrator privileges",
         "-e", "end run",
         scriptPath, manifestPath, installerPath, user]
    }

    /// Runs osascript with the given arguments (see `run`).
    public func run(arguments: [String]) -> AdminResult { runOsascript(arguments) }

    /// osascript status + stderr → result. -128 is "User canceled".
    public static func interpret(status: Int32, stderr: String) -> AdminResult {
        if status == 0 { return .ok }
        if stderr.contains("-128") || stderr.contains("User canceled") { return .cancelled }
        let msg = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failed(msg.isEmpty ? "osascript exit \(status)" : msg)
    }

    public func run(scriptPath: String, manifestPath: String) -> AdminResult {
        runOsascript(Self.arguments(scriptPath: scriptPath, manifestPath: manifestPath))
    }

    private func runOsascript(_ arguments: [String]) -> AdminResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = arguments
        // `do shell script` hands this environment to the root shell: pass nothing but a fixed PATH
        // (no exported functions, BASH_ENV, SHELLOPTS, PS4, …). `bash -p` ignores those too.
        p.environment = Self.environment
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        let err = Pipe()
        p.standardError = err
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return .failed("could not run osascript: \(error.localizedDescription)") }

        let box = StderrBox()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            box.data = err.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            if done.wait(timeout: .now() + 2) == .timedOut { kill(p.processIdentifier, SIGKILL); done.wait() }
            _ = readDone.wait(timeout: .now() + 5)
            return .failed("timed out")
        }
        _ = readDone.wait(timeout: .now() + 5)
        return Self.interpret(status: p.terminationStatus, stderr: String(decoding: box.data, as: UTF8.self))
    }
}

private final class StderrBox: @unchecked Sendable { var data = Data() }

/// The newline-separated file `clean-admin.sh` reads: `rm\t<abs path>` or `snapshot\t<date>`.
public enum AdminManifest {
    /// Frees cached file memory (`/usr/sbin/purge`).
    public static let purgeLine = "purge\tmemory"

    /// Lines for every acceptable entry; `rejected` holds each refused path (or date / title).
    public static func build(_ items: [CleanItem], rules: PathRules) -> (text: String, rejected: [String]) {
        var lines: [String] = [], rejected: [String] = []
        for item in items {
            let e = entries(for: item, rules: rules)
            lines += e.lines
            rejected += e.rejected
        }
        return (lines.map { $0 + "\n" }.joined(), rejected)
    }

    static func entries(for item: CleanItem, rules: PathRules) -> (lines: [String], rejected: [String]) {
        switch item.action {
        case .deleteSnapshot(let date):
            return isSnapshotDate(date) ? (["snapshot\t\(date)"], []) : ([], [date])
        case .deleteContents:
            var lines: [String] = [], rejected: [String] = []
            for url in item.paths {
                if let real = rmTarget(url, rules: rules) { lines.append("rm\t\(real)") }
                else { rejected.append(url.path.isEmpty ? url.absoluteString : url.path) }
            }
            return (lines, rejected)
        case .trash, .command:
            return ([], [item.title])   // never as root
        }
    }

    /// Digits and dashes, starting with a digit (never an option-looking argument).
    static func isSnapshotDate(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, ("0"..."9").contains(first) else { return false }
        return s.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || $0 == "-" }
    }

    /// The real absolute path (resolved parent + leaf) if `url` may go to the manifest: absolute,
    /// no control characters, passes `rules.check`, and below an admin prefix in real-root terms.
    static func rmTarget(_ url: URL, rules: PathRules) -> String? {
        guard url.isFileURL else { return nil }
        let raw = url.path
        guard raw.hasPrefix("/"), !hasControlChars(raw), rules.check(url) else { return nil }
        let comps = raw.split(separator: "/").map(String.init)
        guard let leaf = comps.last else { return nil }
        guard let parent = realParent(comps) else { return nil }
        let realComps = parent + [leaf]
        let real = "/" + realComps.joined(separator: "/")
        guard !hasControlChars(real) else { return nil }
        let root = rules.root
        guard realComps.count > root.count, Array(realComps.prefix(root.count)) == root else { return nil }
        let rel = "/" + realComps.dropFirst(root.count).joined(separator: "/")
        guard isOneLevelBelowAdminPrefix(rel) else { return nil }
        return real
    }

    /// Exactly one component after an admin prefix, so the parent is the root-owned prefix dir
    /// itself (no user-swappable directory between it and the target). "Install macOS " is
    /// followed by a single `<name>.app`.
    static func isOneLevelBelowAdminPrefix(_ rel: String) -> Bool {
        PathRules.adminPrefixes.contains { prefix in
            guard rel.hasPrefix(prefix) else { return false }
            let rest = rel.dropFirst(prefix.count)
            guard !rest.isEmpty, !rest.contains("/") else { return false }
            return prefix.hasSuffix("/") || rest.hasSuffix(".app")
        }
    }

    private static func hasControlChars(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    private static func realParent(_ comps: [String]) -> [String]? {
        guard let r = realpath("/" + comps.dropLast().joined(separator: "/"), nil) else { return nil }
        defer { free(r) }
        return String(cString: r).split(separator: "/").map(String.init)
    }
}

public enum Cleaner {
    public static let notAllowedReason = "not allowed"
    public static let differentFilesystemReason = "different filesystem"

    /// `ELEMENTS_CLEANER_DRY_RUN=1`.
    public static var dryRunRequested: Bool {
        ProcessInfo.processInfo.environment["ELEMENTS_CLEANER_DRY_RUN"] == "1"
    }

    /// Order: running re-check → user deletes/trash → user commands → one admin call.
    /// Failures are recorded per item and the run continues. `ctx.running` must be fresh.
    /// Under `dryRun` it records what it would do in `report.preview` and touches nothing.
    /// `progress` is called on the calling thread. `freeMemory` adds one `purge` (macOS's own command
    /// that frees cached file memory) to the admin step, so storage and RAM are cleaned together.
    public static func clean(_ items: [CleanItem], ctx: ScanContext, rules: PathRules,
                             admin: AdminRunner, adminScript: URL, dryRun: Bool,
                             trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                             progress: (CleanProgress) -> Void = { _ in }, freeMemory: Bool = false)
        -> CleanReport {
        var report = CleanReport()
        var done = 0, total = 0
        func step(_ title: String, admin: Bool = false) {
            progress(CleanProgress(done: done, total: total, current: title, freedBytes: report.freedBytes,
                                   waitingForPassword: admin))
        }
        func previewed(_: CleanItem, _ line: String) {
            report.preview.append(line)
        }
        func skip(_ item: CleanItem, _ reason: String) { report.skipped.append((item.title, reason)) }
        func freed(_ item: CleanItem) { report.freedBytes &+= item.size ?? 0 }

        // 1. Running re-check (owner derived from the path when the scan didn't record one).
        var todo: [CleanItem] = []
        for item in items {
            let owner = item.owner ?? item.paths.first.flatMap { Ownership.owner(forPath: $0, env: ctx.env) }
            if !item.safeWhileOpen && ctx.running.isRunning(owner) {
                report.deferred.append(item)
            } else {
                todo.append(item)
            }
        }
        let adminItems = todo.filter(isAdmin)
        let userItems = todo.filter { !isAdmin($0) }
        total = todo.count
        if dryRun { report.previewBytes = todo.reduce(0) { $0 &+ ($1.size ?? 0) } }

        // 2. User deletes and trash.
        for item in userItems {
            switch item.action {
            case .deleteContents, .trash: step(item.title)
            case .command, .deleteSnapshot: continue
            }
            defer { done += 1 }
            switch item.action {
            case .deleteContents:
                guard !item.paths.isEmpty else { skip(item, "nothing to remove"); continue }
                var firstError: String?
                for url in item.paths {
                    guard rules.check(url) else { firstError = firstError ?? notAllowedReason; continue }
                    if dryRun { previewed(item, "Remove \(url.path)"); continue }
                    if let e = removeLeaf(url, rules: rules) { firstError = firstError ?? e }
                }
                if let e = firstError { skip(item, e) } else if !dryRun { freed(item) }
            case .trash:
                guard !item.paths.isEmpty else { skip(item, "nothing to remove"); continue }
                var firstError: String?
                for url in item.paths {
                    guard rules.checkLeftover(url) else { firstError = firstError ?? notAllowedReason; continue }
                    if dryRun { previewed(item, "Move to Trash \(url.path)"); continue }
                    do { try trash(url) } catch { firstError = firstError ?? error.localizedDescription }
                }
                if let e = firstError { skip(item, e) } else if !dryRun { freed(item) }
            case .command, .deleteSnapshot:
                continue
            }
        }

        // 3. User commands.
        for item in userItems {
            guard case .command(let tool, let args) = item.action else { continue }
            step(item.title)
            defer { done += 1 }
            guard let path = locateTool(tool, in: ctx.env) else { skip(item, "tool not found"); continue }
            if dryRun { previewed(item, "Run \(([tool] + args).joined(separator: " "))"); continue }
            let r = ctx.runner.run(path, args)
            if r.status == 0 { freed(item) } else { skip(item, "exit \(r.status)") }
        }

        // 4. Admin: one manifest, one prompt. An item goes in whole or not at all.
        var included: [CleanItem] = [], lines: [String] = []
        for item in adminItems {
            let e = AdminManifest.entries(for: item, rules: rules)
            if !e.rejected.isEmpty || e.lines.isEmpty { skip(item, notAllowedReason); continue }
            included.append(item)
            lines += e.lines
        }
        if freeMemory { lines.append(AdminManifest.purgeLine) }
        func finish() -> CleanReport {
            done = total
            step("")
            return report
        }
        guard !lines.isEmpty else { return finish() }
        if dryRun {
            for line in lines {
                if line == AdminManifest.purgeLine { report.preview.append("Free up memory (purge)"); continue }
                let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                report.preview.append(parts[0] == "snapshot" ? "Delete snapshot \(parts[1]) (admin)"
                                                             : "Remove (admin) \(parts[1])")
            }
            return finish()
        }
        step(included.isEmpty ? "Freeing up memory" : "System items (admin)", admin: true)
        guard FileManager.default.isReadableFile(atPath: adminScript.path) else {
            included.forEach { skip($0, "admin script missing") }
            return finish()
        }
        let manifest = ctx.env.tmp.appending(path: "elements-clean-\(UUID().uuidString).txt")
        guard writePrivately(lines.map { $0 + "\n" }.joined(), to: manifest.path) else {
            included.forEach { skip($0, "could not write manifest") }
            return finish()
        }
        let result = admin.run(scriptPath: adminScript.path, manifestPath: manifest.path)
        unlink(manifest.path)
        switch result {
        case .ok:
            included.forEach(freed)
            report.memoryPurged = freeMemory
        case .cancelled:
            report.adminCancelled = true
            included.forEach { skip($0, "cancelled") }
        case .failed(let msg):
            included.forEach { skip($0, msg) }
        }
        return finish()
    }

    /// Admin work: anything flagged, and snapshots always.
    private static func isAdmin(_ item: CleanItem) -> Bool {
        if case .deleteSnapshot = item.action { return true }
        return item.needsAdmin
    }

    /// New file only (O_EXCL, never through a link), mode 0600.
    private static func writePrivately(_ text: String, to path: String) -> Bool {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard fchmod(fd, 0o600) == 0 else { unlink(path); return false }
        var bytes = Array(text.utf8)[...]
        while !bytes.isEmpty {
            let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n < 0 { if errno == EINTR { continue }; unlink(path); return false }
            bytes = bytes.dropFirst(n)
        }
        return true
    }

    // MARK: - fd-relative removal (never follows a symlink, never re-walks a path)

    /// Removes `url` itself. Rules are checked immediately before; the parent is opened without
    /// following a final symlink and must be the same directory `realpath` names, and the path that
    /// was actually bound (resolved parent + leaf) must pass the rules too. A symlink leaf is
    /// unlinked as a link. Never crosses into another filesystem: a folder whose device differs from
    /// the parent's is left alone ("different filesystem"). Returns the first error, or nil when gone.
    /// `check` and `device` are test hooks (defaults: `rules.check`, `st_dev`).
    static func removeLeaf(_ url: URL, rules: PathRules, check: ((URL) -> Bool)? = nil,
                           device: @escaping (stat) -> dev_t = { $0.st_dev }) -> String? {
        let check = check ?? { rules.check($0) }
        guard check(url) else { return notAllowedReason }
        let comps = url.path.split(separator: "/").map(String.init)
        guard let leaf = comps.last, leaf != ".", leaf != ".." else { return notAllowedReason }
        let parent = "/" + comps.dropLast().joined(separator: "/")
        guard let rp = realpath(parent, nil) else { return errorString(errno) }
        let resolved = String(cString: rp)
        free(rp)
        var want = stat()
        guard stat(resolved, &want) == 0 else { return errorString(errno) }
        let fd = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return errorString(errno) }
        defer { close(fd) }
        var have = stat()
        guard fstat(fd, &have) == 0 else { return errorString(errno) }
        guard have.st_dev == want.st_dev, have.st_ino == want.st_ino else { return "folder changed during clean" }
        let bound = (resolved == "/" ? "" : resolved) + "/" + leaf
        guard check(URL(fileURLWithPath: bound)) else { return notAllowedReason }
        let walk = Walk(dev: device(have), device: device)
        return leaf.withCString { walk.removeEntry(in: fd, name: $0) }
    }

    /// fd-relative recursive removal pinned to one filesystem.
    private struct Walk {
        let dev: dev_t
        let device: (stat) -> dev_t

        /// Removes `name` inside `dirFD`: a directory recursively (fd-relative), anything else unlinked.
        func removeEntry(in dirFD: Int32, name: UnsafePointer<CChar>) -> String? {
            var st = stat()
            if fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                return errno == ENOENT ? nil : errorString(errno)
            }
            if st.st_mode & S_IFMT == S_IFDIR {
                guard device(st) == dev else { return differentFilesystemReason }
                let inner = removeTree(in: dirFD, name: name)
                if inner == differentFilesystemReason { return inner }
                if unlinkat(dirFD, name, AT_REMOVEDIR) != 0, errno != ENOENT {
                    return inner ?? errorString(errno)
                }
                return inner
            }
            if unlinkat(dirFD, name, 0) != 0, errno != ENOENT { return errorString(errno) }
            return nil
        }

        /// Removes everything inside directory `name` (relative to `dirFD`). Opened with O_NOFOLLOW,
        /// so a directory swapped for a link fails instead of being followed; the opened folder must
        /// still be on `dev`. Continues past errors.
        func removeTree(in dirFD: Int32, name: UnsafePointer<CChar>) -> String? {
            let fd = openat(dirFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return errorString(errno) }
            var st = stat()
            guard fstat(fd, &st) == 0 else { let e = errno; close(fd); return errorString(e) }
            guard device(st) == dev else { close(fd); return differentFilesystemReason }
            guard let dir = fdopendir(fd) else { let e = errno; close(fd); return errorString(e) }
            defer { closedir(dir) }   // closes fd
            var names: [[CChar]] = []
            while let ent = readdir(dir) {
                let len = Int(ent.pointee.d_namlen)
                let n: [CChar] = withUnsafeBytes(of: ent.pointee.d_name) { buf in
                    buf.prefix(len).map { CChar(bitPattern: $0) } + [0]
                }
                if n == [46, 0] || n == [46, 46, 0] { continue }   // "." and ".."
                names.append(n)
            }
            var first: String?
            for n in names {
                if let e = n.withUnsafeBufferPointer({ removeEntry(in: fd, name: $0.baseAddress!) }) { first = first ?? e }
            }
            return first
        }
    }

    private static func errorString(_ code: Int32) -> String { String(cString: strerror(code)) }
}
