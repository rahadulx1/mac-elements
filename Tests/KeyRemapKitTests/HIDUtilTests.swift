@testable import KeyRemapKit

private let fixture = """
Services:
VendorID ProductID LocationID UsagePage Usage RegistryID  Transport Class Product UserClass Built-In
0x258a   0x2a      0x1100000  1         6     0x100026075 USB       AppleUserHIDEventService Gaming KB AppleUserHIDEventDriver 0
0x5ac    0x24f     0x1400000  1         6     0x100000111 USB       AppleUserHIDEventService Magic Keyboard AppleUserHIDEventDriver 0
0x46d    0xc092    0x2340000  1         6     0x100004530 USB       AppleUserHIDEventService G102 LIGHTSYNC Gaming Mouse AppleUserHIDEventDriver 0
0x5ac    0x341     0x0        1         6     0x100000222 SPI       AppleUserHIDEventService Apple Internal Keyboard / Trackpad AppleUserHIDEventDriver 1

Devices:
VendorID ProductID LocationID UsagePage Usage RegistryID  Transport Class Product UserClass Built-In
0x1234   0x1       0x1        1         6     0x1         USB       AppleUserHIDDevice Ghost AppleUserHIDDevice 0
"""

func hidUtilTests() {
    test("parsesExternalKeyboardsOnly") {
        let kbs = HIDUtil.parseKeyboards(fixture)
        expectEqual(kbs.count, 2)
        expectEqual(kbs[0].name, "Gaming KB")
        expectEqual(kbs[0].vendor, 0x258a)
        expectEqual(kbs[0].product, 0x2a)
        expectEqual(kbs[0].isApple, false)
        expectEqual(kbs[1].name, "Magic Keyboard")
        expectEqual(kbs[1].isApple, true)
        expectEqual(kbs[0].matching, "{\"VendorID\":\(0x258a),\"ProductID\":\(0x2a)}")
    }
    test("builtInKeyboardExcluded") {
        expect(!HIDUtil.parseKeyboards(fixture).contains { $0.name.contains("Internal") })
    }
    test("miceThatExposeAKeyboardInterfaceAreIgnored") {
        expect(!HIDUtil.parseKeyboards(fixture).contains { $0.name.contains("Mouse") })
    }
    test("keyboardMouseCombosAreKept") {
        let combo = "0x46d    0xc52b    0x1  1  6  0x1  USB  AppleUserHIDEventService Logitech Keyboard and Mouse Combo AppleUserHIDEventDriver 0"
        let kbs = HIDUtil.parseKeyboards(fixture.replacingOccurrences(of: "Devices:", with: combo + "\n\nDevices:"))
        expect(kbs.contains { $0.name.contains("Combo") })
    }
    test("devicesSectionIgnored") {
        expect(!HIDUtil.parseKeyboards(fixture).contains { $0.name.contains("Ghost") })
    }
    test("duplicateServicesCollapsed") {
        let line = "0x258a   0x2a      0x1100000  1         6     0x100026075 USB       AppleUserHIDEventService Gaming KB AppleUserHIDEventDriver 0"
        let doubled = fixture.replacingOccurrences(of: line, with: line + "\n" + line)
        expectEqual(HIDUtil.parseKeyboards(doubled).count, 2)
    }
    test("mappingJSONFormat") {
        let json = HIDUtil.mappingJSON([KeyPair(src: HID.keyboard(0xE3), dst: HID.keyboard(0xE2))])
        expectEqual(json, "{\"UserKeyMapping\":[{\"HIDKeyboardModifierMappingSrc\":30064771299,\"HIDKeyboardModifierMappingDst\":30064771298}]}")
    }
    test("emptyMappingIsClear") {
        expectEqual(HIDUtil.mappingJSON([]), HIDUtil.clearJSON)
        expectEqual(HIDUtil.clearJSON, "{\"UserKeyMapping\":[]}")
    }
}
