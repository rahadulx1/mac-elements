import Foundation

public enum KeySource: Codable, Hashable, Sendable {
    case key(HIDUsage)
    /// The Apple keyboard Eject key (handled by the event tap only).
    case eject
}

public enum DeviceScope: String, Codable, CaseIterable, Sendable {
    case nonApple, apple, all
}

public struct Rule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var source: KeySource
    public var action: KeyAction
    public var scope: DeviceScope

    public init(id: UUID = UUID(), source: KeySource, action: KeyAction, scope: DeviceScope) {
        self.id = id
        self.source = source
        self.action = action
        self.scope = scope
    }
}
