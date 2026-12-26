import Foundation

/// The Claude plan limits as reported by `claude -p /usage --output-format json`.
public struct ClaudeUsage: Codable, Equatable, Sendable {
    public struct Window: Codable, Equatable, Sendable {
        public let percent: Int
        public let resetsAt: Date?

        public init(percent: Int, resetsAt: Date?) {
            self.percent = percent
            self.resetsAt = resetsAt
        }

        /// nil once the limit has reset: the old number no longer applies and the new one isn't known yet.
        public func currentPercent(at now: Date) -> Int? {
            if let r = resetsAt, r <= now { return nil }
            return percent
        }
    }

    public enum Failure: Error, Equatable, Sendable { case notInstalled, notSignedIn, unreadable }

    public let session: Window?
    public let week: Window?
    public let checkedAt: Date

    public static let checkInterval: TimeInterval = 600

    // MARK: - Reading

    public static func parse(_ output: String, now: Date) -> Result<ClaudeUsage, Failure> {
        struct Reply: Decodable { let is_error: Bool?; let result: String? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(output.utf8)),
              reply.is_error != true, let text = reply.result else { return .failure(.unreadable) }
        var session: Window?, week: Window?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("Current session:") {
                session = window(line, now: now)
            } else if line.hasPrefix("Current week (all models):") {
                week = window(line, now: now)
            }
        }
        if session == nil && week == nil {
            // Without a subscription login, /usage describes the session's cost instead of plan limits.
            return .failure(text.contains("Estimated cost:") || text.contains("Total cost:") ? .notSignedIn : .unreadable)
        }
        return .success(ClaudeUsage(session: session, week: week, checkedAt: now))
    }

    private static func window(_ line: Substring, now: Date) -> Window? {
        guard let m = line.firstMatch(of: #/(\d+)(?:\.\d+)?% used/#), let percent = Int(m.1) else { return nil }
        return Window(percent: percent, resetsAt: resetDate(line, now: now))
    }

    /// "resets Dec 26 at 9:30pm (Asia/Dhaka)"; the year is never given, and the day may be missing.
    private static func resetDate(_ line: Substring, now: Date) -> Date? {
        let pattern = #/resets (?:([A-Z][a-z]{2}) (\d{1,2}) at )?(\d{1,2})(?::(\d{2}))? ?(am|pm) \(([^)]+)\)/#
        guard let m = line.firstMatch(of: pattern), let zone = TimeZone(identifier: String(m.6)),
              let hour12 = Int(m.3), (1...12).contains(hour12) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var c = DateComponents()
        c.hour = hour12 % 12 + (m.5 == "pm" ? 12 : 0)
        c.minute = m.4.flatMap { Int($0) } ?? 0
        c.second = 0
        guard let name = m.1, let day = m.2 else {
            return calendar.nextDate(after: now, matching: c, matchingPolicy: .nextTime)
        }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard let month = months.firstIndex(of: String(name)) else { return nil }
        c.month = month + 1
        c.day = Int(day)
        let year = calendar.component(.year, from: now)
        return (year - 1...year + 1).compactMap { y -> Date? in
            c.year = y
            return calendar.date(from: c)
        }.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }

    // MARK: - Showing

    /// "30% · 44%": 5-hour, then weekly.
    public func menuBarText(at now: Date) -> String {
        [session, week].map { $0?.currentPercent(at: now).map { "\($0)%" } ?? "–" }.joined(separator: " · ")
    }

    /// "2h 17m"; never less than a minute.
    public static func countdown(from now: Date, to date: Date) -> String {
        let minutes = max(1, Int(date.timeIntervalSince(now) / 60))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    // MARK: - Scheduling

    /// Ten minutes after the last attempt, or a minute after a limit resets if that comes first.
    public static func nextCheck(lastAttempt: Date?, usage: ClaudeUsage?, now: Date) -> Date {
        guard let last = lastAttempt, last <= now else { return now }
        let resets = [usage?.session?.resetsAt, usage?.week?.resetsAt]
            .compactMap { $0?.addingTimeInterval(60) }.filter { $0 > last }
        return max(now, ([last.addingTimeInterval(checkInterval)] + resets).min()!)
    }
}
