/// A HID usage as used by `hidutil`: usage page in bits 32+, usage in the low 32 bits.
public typealias HIDUsage = UInt64

public enum HID {
    /// Keyboard/Keypad usage page (0x07).
    public static func keyboard(_ usage: UInt64) -> HIDUsage { 0x7_0000_0000 | usage }
    /// Consumer usage page (0x0C).
    public static func consumer(_ usage: UInt64) -> HIDUsage { 0xC_0000_0000 | usage }
}
