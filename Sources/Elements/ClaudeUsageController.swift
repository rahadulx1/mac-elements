import AppKit
import CleanerKit
import Combine
import SystemStatsKit

/// Claude plan limits, read by asking the installed Claude Code (`claude -p /usage`): no tokens are used and the
/// login is never touched. Runs only while the panel section or the menu bar item is switched on.
@MainActor
final class ClaudeUsageController: ObservableObject {
    static let shared = ClaudeUsageController()

    /// The last good reading, saved so the panel has something to show at once.
    @Published private(set) var usage: ClaudeUsage?
    /// Why the latest check failed; nil when it worked.
    @Published private(set) var failure: ClaudeUsage.Failure?
    @Published private(set) var checking = false
    @Published private(set) var showInMenuBar: Bool
    @Published private(set) var menuBarItems: [StatsController.LabelItem] = []

    private enum Keys { static let menuBar = "claude.menuBar", last = "claude.lastUsage" }
    private let defaults = UserDefaults.standard
    private var started = false
    private var sectionShown = false
    private var paused = false
    private var lastAttempt: Date?
    private var timer: Timer?
    private var subscription: AnyCancellable?

    private init() {
        showInMenuBar = defaults.bool(forKey: Keys.menuBar)
        usage = defaults.data(forKey: Keys.last).flatMap { try? JSONDecoder().decode(ClaudeUsage.self, from: $0) }
        lastAttempt = usage?.checkedAt
    }

    /// Not called in screenshot mode, which only shows the saved reading.
    func start() {
        guard !started else { return }
        started = true
        let ws = NSWorkspace.shared.notificationCenter
        for (name, pause) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false),
                              (NSWorkspace.sessionDidResignActiveNotification, true),
                              (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.paused = pause
                    self.updateMenuBar()
                    self.schedule(minimumDelay: 10) // the network needs a moment after waking
                }
            }
        }
        subscription = PanelSettings.shared.$hidden.map { !$0.contains(.claude) }.removeDuplicates()
            .sink { [weak self] shown in
                self?.sectionShown = shown
                self?.schedule()
            }
        updateMenuBar()
    }

    func setShowInMenuBar(_ on: Bool) {
        guard on != showInMenuBar else { return }
        showInMenuBar = on
        defaults.set(on, forKey: Keys.menuBar)
        updateMenuBar()
        schedule()
    }

    /// The panel opened: check now only if the reading is out of date.
    func panelOpened() { schedule() }

    func refresh() {
        guard started, !checking else { return }
        checking = true
        timer?.invalidate()
        timer = nil
        Task.detached(priority: .utility) {
            let result = Self.read()
            await MainActor.run { self.finish(result) }
        }
    }

    private func finish(_ result: Result<ClaudeUsage, ClaudeUsage.Failure>) {
        lastAttempt = Date()
        checking = false
        switch result {
        case .success(let u):
            usage = u
            if failure != nil { failure = nil }
            if let data = try? JSONEncoder().encode(u) { defaults.set(data, forKey: Keys.last) }
        case .failure(let f):
            if failure != f { failure = f }
        }
        updateMenuBar()
        schedule()
    }

    /// One single-shot timer for the next check; none while nothing shows the numbers.
    private func schedule(minimumDelay: TimeInterval = 0) {
        timer?.invalidate()
        timer = nil
        guard started, !checking, !paused, sectionShown || showInMenuBar else { return }
        let now = Date()
        let next = ClaudeUsage.nextCheck(lastAttempt: lastAttempt, usage: usage, now: now)
        let delay = max(next.timeIntervalSince(now), minimumDelay)
        guard delay > 0 else { return refresh() }
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        t.tolerance = min(60, delay * 0.25)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func updateMenuBar() {
        let items = showInMenuBar
            ? [StatsController.LabelItem(metric: nil, symbol: "asterisk", text: usage?.menuBarText(at: Date()) ?? "–")] : []
        if items != menuBarItems { menuBarItems = items }
    }

    // MARK: - Asking Claude Code

    private nonisolated static func read() -> Result<ClaudeUsage, ClaudeUsage.Failure> {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var env = CleanerEnvironment.live()
        env.toolSearchPaths = ["\(home)/.local/bin", "\(home)/.claude/local", "\(home)/.npm-global/bin", "\(home)/.volta/bin"]
            + env.toolSearchPaths
        guard let claude = locateTool("claude", in: env) else { return .failure(.notInstalled) }
        // Safe mode skips the user's hooks, plugins and MCP servers: a third of the CPU time, and no side effects.
        let out = ProcessRunner(timeout: 30, extraPath: env.toolSearchPaths).run("/usr/bin/env", [
            "DISABLE_AUTOUPDATER=1", claude, "-p", "/usage", "--output-format", "json",
            "--no-session-persistence", "--safe-mode", "--strict-mcp-config",
        ])
        return ClaudeUsage.parse(out.stdout, now: Date())
    }
}
