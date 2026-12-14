import Foundation

public struct CatalogKey: Hashable, Sendable {
    public let usage: HIDUsage
    public let name: String
    public let macKeyCode: UInt16
}

/// Keys the UI can show and capture: macOS virtual key code <-> USB HID keyboard usage.
public enum KeyCatalog {
    // (name, HID keyboard usage, macOS virtual key code)
    private static let table: [(String, UInt64, UInt16)] = {
        var t: [(String, UInt64, UInt16)] = [
            ("Left Ctrl", 0xE0, 59), ("Left Shift", 0xE1, 56), ("Left Alt", 0xE2, 58), ("Left Win", 0xE3, 55),
            ("Right Ctrl", 0xE4, 62), ("Right Shift", 0xE5, 60), ("Right Alt", 0xE6, 61), ("Right Win", 0xE7, 54),
            ("Caps Lock", 0x39, 57),
            ("Esc", 0x29, 53), ("Tab", 0x2B, 48), ("Return", 0x28, 36), ("Space", 0x2C, 49),
            ("Backspace", 0x2A, 51), ("Forward Delete", 0x4C, 117),
            ("Left Arrow", 0x50, 123), ("Right Arrow", 0x4F, 124), ("Down Arrow", 0x51, 125), ("Up Arrow", 0x52, 126),
            ("Home", 0x4A, 115), ("End", 0x4D, 119), ("Page Up", 0x4B, 116), ("Page Down", 0x4E, 121),
            ("-", 0x2D, 27), ("=", 0x2E, 24), ("[", 0x2F, 33), ("]", 0x30, 30), ("\\", 0x31, 42),
            (";", 0x33, 41), ("'", 0x34, 39), ("`", 0x35, 50), (",", 0x36, 43), (".", 0x37, 47), ("/", 0x38, 44),
        ]
        let fKeyCodes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
                                   105, 107, 113, 106, 64, 79, 80, 90]
        for (i, code) in fKeyCodes.enumerated() {
            t.append(("F\(i + 1)", i < 12 ? 0x3A + UInt64(i) : 0x68 + UInt64(i - 12), code))
        }
        // Letters A-Z (HID 0x04...) with their ANSI virtual key codes.
        let letterCodes: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        for (i, code) in letterCodes.enumerated() {
            t.append((String(UnicodeScalar(UInt8(65 + i))), 0x04 + UInt64(i), code))
        }
        // Digits 1-9, 0 (HID 0x1E...0x27).
        let digitCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]
        for (i, code) in digitCodes.enumerated() {
            t.append((String((i + 1) % 10), 0x1E + UInt64(i), code))
        }
        return t
    }()

    public static let keys: [CatalogKey] = table.map {
        CatalogKey(usage: HID.keyboard($0.1), name: $0.0, macKeyCode: $0.2)
    }

    private static let byKeyCode = Dictionary(uniqueKeysWithValues: keys.map { ($0.macKeyCode, $0) })
    private static let byUsage = Dictionary(uniqueKeysWithValues: keys.map { ($0.usage, $0) })
    private static let mediaNames: [HIDUsage: String] = [
        HID.consumer(0xB6): "Previous", HID.consumer(0xCD): "Play/Pause", HID.consumer(0xB5): "Next",
        HID.consumer(0xE2): "Mute", HID.consumer(0xEA): "Volume Down", HID.consumer(0xE9): "Volume Up",
    ]

    public static func key(forMacKeyCode code: UInt16) -> CatalogKey? { byKeyCode[code] }
    public static func key(forUsage usage: HIDUsage) -> CatalogKey? { byUsage[usage] }

    public static func name(for usage: HIDUsage) -> String {
        byUsage[usage]?.name ?? mediaNames[usage] ?? String(format: "Key 0x%X", usage & 0xFFFF)
    }
}
