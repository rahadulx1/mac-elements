@testable import KeyRemapKit

func hidTests() {
    test("hidUsageHelpers") {
        expectEqual(HID.keyboard(0xE3), 0x7_0000_00E3)
        expectEqual(HID.consumer(0xCD), 0xC_0000_00CD)
    }
}
