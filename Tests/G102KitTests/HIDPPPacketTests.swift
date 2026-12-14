@testable import G102Kit

func hidppPacketTests() {
    test("longPacketLayout") {
        let p = HIDPPPacket.long(featureIndex: 0x0E, function: 1, params: [0x00, 0x01, 0xFF, 0, 0])
        expectEqual(p.count, 20)
        expectEqual(Array(p.prefix(9)), [0x11, 0xFF, 0x0E, 0x1B, 0x00, 0x01, 0xFF, 0, 0])
        expect(p.dropFirst(9).allSatisfy { $0 == 0 })
    }
    test("longPacketTruncatesOversizedParams") {
        let p = HIDPPPacket.long(featureIndex: 1, function: 0, params: Array(repeating: 7, count: 17))
        expectEqual(p.count, 20)
        expectEqual(p[19], 7)
    }
    test("responseParsesError") {
        let r = HIDPPResponse([0x11, 0xFF, 0xFF, 0x0E, 0x1B, 0x05] + Array(repeating: 0, count: 14))
        expectEqual(r?.isError, true)
        expectEqual(r?.errorCode, 5)
        expectEqual(r?.featureIndex, 0x0E)
        expectEqual(r?.function, 1)
    }
    test("responseParsesNormal") {
        let r = HIDPPResponse([0x11, 0xFF, 0x00, 0x0B, 0x0E, 0x00] + Array(repeating: 0, count: 14))
        expectEqual(r?.isError, false)
        expectEqual(r?.featureIndex, 0)
        expectEqual(r?.function, 0)
        expectEqual(r?.params.first, 0x0E)
        expectEqual(r?.params.count, 16)
    }
    test("responseRejectsShortFrame") {
        expect(HIDPPResponse([0x11, 0xFF, 0x00]) == nil)
    }
}
