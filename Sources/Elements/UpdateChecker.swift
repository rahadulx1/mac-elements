import AppKit

/// Checks GitHub once a day for a newer Elements release. Sends no data beyond the request itself.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    static let releasesAPI = URL(string: "https://api.github.com/repos/rahadulx1/mac-elements/releases/latest")!

    @Published private(set) var enabled: Bool
    /// A newer release: (version, page URL).
    @Published private(set) var available: (version: String, url: URL)?
    @Published private(set) var checking = false
    @Published private(set) var lastResult: String?
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    private init() {
        enabled = defaults.object(forKey: "updates.check") as? Bool ?? true
    }

    func start() {
        guard enabled, timer == nil else { return }
        let last = defaults.object(forKey: "updates.lastCheck") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) > 86_400 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { MainActor.assumeIsolated { self.check() } }
        }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { _ in
            MainActor.assumeIsolated {
                let last = UserDefaults.standard.object(forKey: "updates.lastCheck") as? Date ?? .distantPast
                if Date().timeIntervalSince(last) > 86_400 { UpdateChecker.shared.check() }
            }
        }
        t.tolerance = 1800
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        defaults.set(on, forKey: "updates.check")
        if on { start() } else { timer?.invalidate(); timer = nil }
    }

    func check(userInitiated: Bool = false) {
        guard !checking else { return }
        checking = true
        var request = URLRequest(url: Self.releasesAPI, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Elements", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, _, error in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let tag = (json?["tag_name"] as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let page = (json?["html_url"] as? String).flatMap(URL.init(string:))
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.finish(tag: tag, page: page, failed: error != nil || tag == nil, userInitiated: userInitiated) }
            }
        }.resume()
    }

    private func finish(tag: String?, page: URL?, failed: Bool, userInitiated: Bool) {
        checking = false
        guard !failed, let tag, let page else { lastResult = "Couldn't reach GitHub."; return }
        defaults.set(Date(), forKey: "updates.lastCheck")
        if Self.isNewer(tag, than: current) {
            let isNew = available?.version != tag
            available = (tag, page)
            lastResult = "Version \(tag) is available."
            if isNew && !userInitiated && defaults.string(forKey: "updates.notified") != tag {
                defaults.set(tag, forKey: "updates.notified")
                Notifier.shared.post(id: "update", title: "Elements \(tag) is available",
                                     body: "You have \(current). Click to open the download page.", action: .url(page))
            }
        } else {
            available = nil
            lastResult = "Elements is up to date."
        }
    }

    /// Numeric comparison of dotted versions ("1.10.0" > "1.9.2").
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    func openDownload() { if let u = available?.url { NSWorkspace.shared.open(u) } }
}
