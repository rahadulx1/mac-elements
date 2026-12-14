@testable import KeyRemapKit

func keyCatalogTests() {
    test("macKeyCodesMapToHID") {
        let cases: [(UInt16, UInt64)] = [(55, 0xE3), (58, 0xE2), (54, 0xE7), (61, 0xE6), (122, 0x3A), (96, 0x3E), (105, 0x68), (0, 0x04)]
        for (code, usage) in cases {
            expectEqual(KeyCatalog.key(forMacKeyCode: code)?.usage, HID.keyboard(usage))
        }
    }
    test("unknownKeyCodeIsNil") {
        expect(KeyCatalog.key(forMacKeyCode: 999) == nil)
    }
    test("usagesAndKeyCodesAreUnique") {
        expectEqual(Set(KeyCatalog.keys.map(\.usage)).count, KeyCatalog.keys.count)
        expectEqual(Set(KeyCatalog.keys.map(\.macKeyCode)).count, KeyCatalog.keys.count)
    }
    test("namesAreReadable") {
        expect(KeyCatalog.name(for: HID.keyboard(0xE3)).contains("Win"))
        expect(KeyCatalog.name(for: HID.keyboard(0xE2)).contains("Alt"))
        expect(KeyCatalog.name(for: HID.keyboard(0xFFFF)).hasPrefix("Key "))
        expectEqual(KeyCatalog.name(for: HID.consumer(0xCD)), "Play/Pause")
    }
}
