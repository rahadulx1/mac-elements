import AppKit

/// Reads and replaces system pointers. The real one talks to the window server; tests use a fake.
public protocol CursorSystem {
    func current(_ name: String) -> CursorImage?
    func register(_ name: String, _ cursor: CursorImage) -> Bool
    /// Removes the replaced numbered pointers (`com.apple.cursor.N`). The arrow and text cursor aren't covered.
    func unregisterNumbered()
    /// macOS's own picture for a numbered pointer. Only reliable once the replacement is unregistered.
    func stock(_ name: String) -> CursorImage?
}

/// Switches the system pointers to another set and back.
///
/// macOS can supply its own numbered pointers again, but not the arrow and text cursor, so a copy of those two is
/// saved before they are replaced.
public struct CursorSwitcher {
    /// The arrow and text cursor go by several names; macOS 27 draws from the "S" ones.
    public static let aliases = [
        "com.apple.coregraphics.Arrow": ["com.apple.coregraphics.ArrowS", "com.apple.cursor.0"],
        "com.apple.coregraphics.IBeam": ["com.apple.coregraphics.IBeamS", "com.apple.cursor.1"],
    ]

    let system: CursorSystem
    let set: CursorSet
    let backup: URL

    public init(system: CursorSystem, set: CursorSet, backup: URL) {
        self.system = system
        self.set = set
        self.backup = backup
    }

    /// Whether the arrow and text cursor are the ones from the set. macOS can put its own back at any time.
    public var isApplied: Bool {
        Self.aliases.keys.allSatisfy { name in
            guard let ours = set.cursors[name], let now = system.current(name) else { return false }
            return now.hasSameShape(as: ours)
        }
    }

    /// false when macOS refused, in which case the pointers may be only partly changed.
    public func apply() -> Bool {
        saveOriginals()
        return !set.cursors.isEmpty && set.cursors.sorted { $0.key < $1.key }.allSatisfy { name, cursor in
            ([name] + (Self.aliases[name] ?? [])).allSatisfy { system.register($0, cursor) }
        }
    }

    /// false when no copy of the original arrow or text cursor exists: they come back at the next login.
    public func restore() -> Bool {
        let originals = (try? Data(contentsOf: backup)).flatMap(CursorSet.init(data:)) ?? CursorSet()
        system.unregisterNumbered()
        // Apps register a numbered pointer once, the first time they use it. Those already open would show an arrow
        // instead of the hand, so macOS's own pictures are put back for them.
        for name in set.cursors.keys where Self.aliases[name] == nil {
            if let own = system.stock(name) { _ = system.register(name, own) }
        }
        return Self.aliases.keys.sorted().reduce(true) { ok, name in
            guard let now = system.current(name), let ours = set.cursors[name], now.hasSameShape(as: ours) else { return ok }
            guard let original = originals.cursors[name] else { return false }
            // The numbered alias was already put back above.
            return [name, Self.aliases[name]![0]].allSatisfy { system.register($0, original) } && ok
        }
    }

    /// Keeps the newest original: a macOS update or a changed pointer setting can bring a different one.
    private func saveOriginals() {
        var saved = (try? Data(contentsOf: backup)).flatMap(CursorSet.init(data:)) ?? CursorSet()
        var changed = false
        for name in Self.aliases.keys {
            guard let now = system.current(name), let ours = set.cursors[name], !now.hasSameShape(as: ours) else { continue }
            saved.cursors[name] = now
            changed = true
        }
        guard changed, let data = try? saved.data() else { return }
        try? FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: backup, options: .atomic)
    }
}
