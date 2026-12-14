// Placeholder so Task 2 compiles; the real table is written test-first in Task 3.
public enum KeyCatalog {
    public static func name(for usage: HIDUsage) -> String { "Key" }
    public static func key(forMacKeyCode: UInt16) -> CatalogKey? { nil }
}
public struct CatalogKey: Hashable, Sendable { public let name: String }
