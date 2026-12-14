public struct KeyPair: Equatable, Sendable {
    public let src: HIDUsage
    public let dst: HIDUsage
    public init(src: HIDUsage, dst: HIDUsage) { self.src = src; self.dst = dst }
}

public struct CompiledRules: Equatable, Sendable {
    public var nonApple: [KeyPair] = []
    public var apple: [KeyPair] = []
    /// macOS virtual key code of a hidden trigger key -> the action the event tap performs.
    public var triggers: [Int64: KeyAction] = [:]
    public var eject: KeyAction?
    public init() {}
}

public enum CompileError: Error, Equatable {
    case duplicateSource(KeySource)
    case tooManyTriggeredActions(max: Int)
    case invalidEjectAction
    case duplicateEject
    /// A rule targets F13-F20, which are reserved for routing tap-handled actions.
    case reservedTriggerKey
}

/// Hidden keys (F13-F20) that tap-handled actions are routed through.
public enum TriggerKeys {
    public static let all: [(usage: HIDUsage, keyCode: Int64)] = [
        (HID.keyboard(0x68), 105), (HID.keyboard(0x69), 107), (HID.keyboard(0x6A), 113), (HID.keyboard(0x6B), 106),
        (HID.keyboard(0x6C), 64), (HID.keyboard(0x6D), 79), (HID.keyboard(0x6E), 80), (HID.keyboard(0x6F), 90),
    ]
}

public func compile(_ rules: [Rule]) throws -> CompiledRules {
    var out = CompiledRules()
    var seenNonApple = Set<HIDUsage>()
    var seenApple = Set<HIDUsage>()
    var triggerIndex: [KeyAction: Int] = [:]

    func destination(for action: KeyAction) throws -> HIDUsage {
        switch action {
        case .key(let u), .media(let u):
            if TriggerKeys.all.contains(where: { $0.usage == u }) { throw CompileError.reservedTriggerKey }
            return u
        case .combo(let keyCode, _) where TriggerKeys.all.contains(where: { $0.keyCode == Int64(keyCode) }):
            throw CompileError.reservedTriggerKey
        default:
            if let i = triggerIndex[action] { return TriggerKeys.all[i].usage }
            let i = triggerIndex.count
            guard i < TriggerKeys.all.count else {
                throw CompileError.tooManyTriggeredActions(max: TriggerKeys.all.count)
            }
            triggerIndex[action] = i
            out.triggers[TriggerKeys.all[i].keyCode] = action
            return TriggerKeys.all[i].usage
        }
    }

    for rule in rules {
        switch rule.source {
        case .eject:
            guard rule.action.needsTrigger else { throw CompileError.invalidEjectAction }
            guard out.eject == nil else { throw CompileError.duplicateEject }
            out.eject = rule.action
        case .key(let src):
            let forNonApple = rule.scope != .apple
            let forApple = rule.scope != .nonApple
            if (forNonApple && seenNonApple.contains(src)) || (forApple && seenApple.contains(src)) {
                throw CompileError.duplicateSource(rule.source)
            }
            if forNonApple { seenNonApple.insert(src) }
            if forApple { seenApple.insert(src) }
            let dst = try destination(for: rule.action)
            if dst == src { continue }
            let pair = KeyPair(src: src, dst: dst)
            if forNonApple { out.nonApple.append(pair) }
            if forApple { out.apple.append(pair) }
        }
    }
    return out
}
