import Foundation

public struct RuleStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public static var standardURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Elements/keyboard-rules.json")
    }

    /// Missing file -> defaults. Unreadable or uncompilable file -> kept as `<name>.bak`, defaults returned.
    public func load() -> RuleSet {
        guard let data = try? Data(contentsOf: url) else { return .defaults }
        // A set that decodes but can't compile would leave the keyboard unmapped, so treat it as corrupt too.
        if let set = try? JSONDecoder().decode(RuleSet.self, from: data), (try? compile(set.rules)) != nil { return set }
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
