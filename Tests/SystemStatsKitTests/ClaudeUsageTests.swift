import Foundation
@testable import SystemStatsKit

private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
private func json(_ result: String, error: Bool = false) -> String {
    let data = try! JSONSerialization.data(withJSONObject: ["is_error": error, "result": result])
    return String(decoding: data, as: UTF8.self)
}

func claudeUsageTests() {
    let now = date("2026-12-26T13:15:00Z")
    let real = """
    You are currently using your subscription to power your Claude Code usage

    Current session: 30% used · 2h 43m of 5h · resets Dec 26 at 9:30pm (Asia/Dhaka)
    Current week (all models): 44% used · day 6 of 7 · resets Dec 28 at 7am (Asia/Dhaka)
    Current week (Sonnet only): 91% used · resets Dec 28 at 7am (Asia/Dhaka)

    Last 24h · 281 requests · 3 sessions
      89%  Start fresh when you switch tasks · run /clear
    """
    func parsed(_ s: String, _ now: Date = now) -> ClaudeUsage? { try? ClaudeUsage.parse(json(s), now: now).get() }
    func failure(_ s: String) -> ClaudeUsage.Failure? {
        if case .failure(let f) = ClaudeUsage.parse(s, now: now) { return f }
        return nil
    }

    test("claudeParsesBothLimits") {
        let u = parsed(real)
        expectEqual(u?.session, .init(percent: 30, resetsAt: date("2026-12-26T15:30:00Z")))
        expectEqual(u?.week, .init(percent: 44, resetsAt: date("2026-12-28T01:00:00Z")))
        expectEqual(u?.checkedAt, now)
    }
    test("claudeResetAcrossNewYear") {
        let u = parsed("Current week (all models): 5% used · resets Jan 2 at 7am (UTC)", date("2026-12-28T00:00:00Z"))
        expectEqual(u?.week?.resetsAt, date("2027-01-02T07:00:00Z"))
    }
    test("claudeResetTimeOnlyIsNextOccurrence") {
        expectEqual(parsed("Current session: 5% used · resets 1am (UTC)")?.session?.resetsAt, date("2026-12-27T01:00:00Z"))
    }
    test("claudeMissingResetOrLimit") {
        let u = parsed("Current session: 0% used")
        expectEqual(u?.session, .init(percent: 0, resetsAt: nil))
        expect(u != nil && u?.week == nil)
    }
    test("claudeFailures") {
        expectEqual(failure(json("Estimated cost:        $0.0000\nTotal duration (API):  0s")), .notSignedIn)
        expectEqual(failure(json("Something new")), .unreadable)
        expectEqual(failure(json(real, error: true)), .unreadable)
        expectEqual(failure(""), .unreadable)
    }
    test("claudeWindowThatResetHasNoPercent") {
        let w = ClaudeUsage.Window(percent: 90, resetsAt: now)
        expectEqual(w.currentPercent(at: now.addingTimeInterval(-1)), 90)
        expect(w.currentPercent(at: now) == nil)
    }
    test("claudeMenuBarText") {
        expectEqual(parsed(real)?.menuBarText(at: now), "30% · 44%")
        expectEqual(parsed(real)?.menuBarText(at: date("2026-12-26T16:00:00Z")), "– · 44%")
    }
    test("claudeCountdown") {
        expectEqual(ClaudeUsage.countdown(from: now, to: now.addingTimeInterval(2 * 3600 + 17 * 60)), "2h 17m")
        expectEqual(ClaudeUsage.countdown(from: now, to: now.addingTimeInterval(17 * 60)), "17m")
        expectEqual(ClaudeUsage.countdown(from: now, to: now.addingTimeInterval(20)), "1m")
    }
    test("claudeNextCheck") {
        let u = parsed(real)
        // Ten minutes after the last attempt…
        expectEqual(ClaudeUsage.nextCheck(lastAttempt: now, usage: u, now: now), now.addingTimeInterval(600))
        // …or a minute after a limit resets, when that comes first.
        let late = date("2026-12-26T15:25:00Z")
        expectEqual(ClaudeUsage.nextCheck(lastAttempt: late, usage: u, now: late), date("2026-12-26T15:31:00Z"))
        // A reset that already passed before the last attempt doesn't cause a loop.
        let after = date("2026-12-26T15:40:00Z")
        expectEqual(ClaudeUsage.nextCheck(lastAttempt: after, usage: u, now: after), after.addingTimeInterval(600))
        // Overdue (after sleep) or never checked: now.
        expectEqual(ClaudeUsage.nextCheck(lastAttempt: now, usage: u, now: after), after)
        expectEqual(ClaudeUsage.nextCheck(lastAttempt: nil, usage: nil, now: now), now)
        // A last attempt in the future (the clock was changed) doesn't stop the checks.
        expectEqual(ClaudeUsage.nextCheck(lastAttempt: after, usage: u, now: now), now)
    }
}
