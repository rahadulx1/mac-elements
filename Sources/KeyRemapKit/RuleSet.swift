import Foundation

public struct RuleSet: Codable, Equatable, Sendable {
    public var version: Int
    public var rules: [Rule]

    public init(version: Int = 1, rules: [Rule]) {
        self.version = version
        self.rules = rules
    }

    /// Changes one rule by id. Returns false (and changes nothing) when the rule no longer exists.
    @discardableResult
    public mutating func updateRule(_ id: UUID, _ change: (inout Rule) -> Void) -> Bool {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return false }
        change(&rules[i])
        return true
    }

    /// The Make Magic layout.
    public static var defaults: RuleSet {
        func k(_ u: UInt64) -> HIDUsage { HID.keyboard(u) }
        func pc(_ src: UInt64, _ action: KeyAction) -> Rule {
            Rule(source: .key(k(src)), action: action, scope: .nonApple)
        }
        let cmdR = KeyAction.combo(keyCode: 0x0F, modifiers: [.command])
        let shot = KeyAction.combo(keyCode: 0x15, modifiers: [.command, .shift])
        let media: [UInt64] = [0xB6, 0xCD, 0xB5, 0xE2, 0xEA, 0xE9]
        var rules: [Rule] = [
            pc(0xE3, .key(k(0xE2))), pc(0xE2, .key(k(0xE3))),
            pc(0xE7, .key(k(0xE6))), pc(0xE6, .key(k(0xE7))),
            pc(0x3A, .lockScreen), pc(0x3B, .key(k(0x45))), pc(0x3C, .missionControl),
            pc(0x3D, .launchpad), pc(0x3E, cmdR), pc(0x3F, shot),
        ]
        for (i, m) in media.enumerated() { rules.append(pc(0x40 + UInt64(i), .media(HID.consumer(m)))) }
        rules.append(Rule(source: .key(k(0x3E)), action: cmdR, scope: .apple))
        rules.append(Rule(source: .key(k(0x3F)), action: shot, scope: .apple))
        rules.append(Rule(source: .eject, action: .lockScreen, scope: .all))
        return RuleSet(rules: rules)
    }
}
