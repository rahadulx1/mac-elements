import Foundation

public struct RuleStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public static var standardURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Elements/keyboard-rules.json")
    }

    /// Missing file -> defaults. Unreadable file -> kept as `<name>.bak`, defaults returned.
    public func load() -> RuleSet {
        guard let data = try? Data(contentsOf: url) else { return .defaults }
        if let set = try? JSONDecoder().decode(RuleSet.self, from: data) { return set }
        let bak = url.appendingPathExtension("bak")
        try? FileManager.default.removeItem(at: bak)
        try? FileManager.default.moveItem(at: url, to: bak)
        return .defaults
    }

    public func save(_ set: RuleSet) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(set).write(to: url, options: .atomic)
    }
}
