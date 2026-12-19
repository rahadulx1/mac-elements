import Foundation
import Darwin

public struct CleanReport: Sendable {
    /// Sum of sizes of items that succeeded.
    public var freedBytes: UInt64
    /// `item` is the item's title.
    public var skipped: [(item: String, reason: String)]
    /// Items whose app was open: not touched; clean them once it quits.
    public var deferred: [CleanItem] = []
    /// Dry run only: one line per action that would have been taken ("Remove /path", "Run brew …").
    public var preview: [String]
    /// Dry run only: sum of the sizes of the items in `preview`.
    public var previewBytes: UInt64

    public init(freedBytes: UInt64 = 0, skipped: [(item: String, reason: String)] = [],
                preview: [String] = [], previewBytes: UInt64 = 0) {
        self.freedBytes = freedBytes
        self.skipped = skipped
        self.preview = preview
        self.previewBytes = previewBytes
    }
}

/// Reported while cleaning: before each item, and once at the end (`current` empty, `done == total`).
public struct CleanProgress: Sendable, Equatable {
    public var done: Int
    public var total: Int
    /// Title of the item being cleaned now.
    public var current: String
    public var freedBytes: UInt64

    public init(done: Int, total: Int, current: String, freedBytes: UInt64) {
        self.done = done
        self.total = total
        self.current = current
        self.freedBytes = freedBytes
    }
}

public enum Cleaner {
    public static let notAllowedReason = "not allowed"
    public static let differentFilesystemReason = "different filesystem"

    /// `ELEMENTS_CLEANER_DRY_RUN=1`.
    public static var dryRunRequested: Bool {
        ProcessInfo.processInfo.environment["ELEMENTS_CLEANER_DRY_RUN"] == "1"
    }

    /// Order: running re-check → `brew` commands → user deletes/trash → other user commands.
    /// Homebrew runs first because `brew cleanup` rebuilds part of its cache (the API index), which
    /// would otherwise reappear right after the "Homebrew cache" row emptied it.
    /// Everything runs as the user; nothing here ever asks for a password.
    /// Failures are recorded per item and the run continues. `ctx.running` must be fresh.
    /// Under `dryRun` it records what it would do in `report.preview` and touches nothing.
    /// `progress` is called on the calling thread.
    public static func clean(_ items: [CleanItem], ctx: ScanContext, rules: PathRules, dryRun: Bool,
                             trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                             progress: (CleanProgress) -> Void = { _ in }) -> CleanReport {
        var report = CleanReport()
        var done = 0, total = 0
        func step(_ title: String) {
            progress(CleanProgress(done: done, total: total, current: title, freedBytes: report.freedBytes))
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
        total = todo.count
        if dryRun { report.previewBytes = todo.reduce(0) { $0 &+ ($1.size ?? 0) } }

        func runCommand(_ item: CleanItem, tool: String, args: [String]) {
            step(item.title)
            defer { done += 1 }
            guard let path = locateTool(tool, in: ctx.env) else { skip(item, "tool not found"); return }
            if dryRun { previewed(item, "Run \(([tool] + args).joined(separator: " "))"); return }
            let r = ctx.runner.run(path, args)
            if r.status == 0 { freed(item) } else { skip(item, "exit \(r.status)") }
        }

        // 2. Homebrew first (see above).
        for item in todo {
            guard case .command(let tool, let args) = item.action, tool == "brew" else { continue }
            runCommand(item, tool: tool, args: args)
        }

        // 3. User deletes and trash.
        for item in todo {
            switch item.action {
            case .deleteContents:
                step(item.title)
                defer { done += 1 }
                guard !item.paths.isEmpty else { skip(item, "nothing to remove"); continue }
                var firstError: String?
                for url in item.paths {
                    guard rules.check(url) else { firstError = firstError ?? notAllowedReason; continue }
                    if dryRun { previewed(item, "Remove \(url.path)"); continue }
                    if let e = removeLeaf(url, rules: rules) { firstError = firstError ?? e }
                }
                if let e = firstError { skip(item, e) } else if !dryRun { freed(item) }
            case .trash:
                step(item.title)
                defer { done += 1 }
                guard !item.paths.isEmpty else { skip(item, "nothing to remove"); continue }
                var firstError: String?
                for url in item.paths {
                    guard rules.checkLeftover(url) else { firstError = firstError ?? notAllowedReason; continue }
                    if dryRun { previewed(item, "Move to Trash \(url.path)"); continue }
                    do { try trash(url) } catch { firstError = firstError ?? error.localizedDescription }
                }
                if let e = firstError { skip(item, e) } else if !dryRun { freed(item) }
            case .command:
                continue
            }
        }

        // 4. The other user commands.
        for item in todo {
            guard case .command(let tool, let args) = item.action, tool != "brew" else { continue }
            runCommand(item, tool: tool, args: args)
        }

        done = total
        step("")
        return report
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
