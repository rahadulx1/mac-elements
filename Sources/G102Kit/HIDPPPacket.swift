/// HID++ 2.0 framing for the Logitech vendor HID interface.
public enum HIDPPPacket {
    public static let longReportID: UInt8 = 0x11
    public static let longLength = 20
    public static let deviceIndex: UInt8 = 0xFF
    public static let softwareID: UInt8 = 0x0B

    /// A 20-byte long report. Params are zero-padded and truncated to 16 bytes.
    public static func long(featureIndex: UInt8, function: UInt8, params: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [longReportID, deviceIndex, featureIndex, (function << 4) | softwareID]
        out += params.prefix(longLength - 4)
        out += Array(repeating: 0, count: longLength - out.count)
        return out
    }
}

public struct HIDPPResponse: Equatable, Sendable {
    public let featureIndex: UInt8
    public let function: UInt8
    public let softwareID: UInt8
    public let params: [UInt8]
    public let isError: Bool
    public let errorCode: UInt8?

    /// Parses a short (0x10) or long (0x11) report. Error frames have byte 2 == 0xFF.
    public init?(_ bytes: [UInt8]) {
        guard bytes.count >= 4, bytes[0] == 0x10 || bytes[0] == 0x11 else { return nil }
        if bytes[2] == 0xFF {
            guard bytes.count >= 6 else { return nil }
            isError = true
            featureIndex = bytes[3]
            function = bytes[4] >> 4
            softwareID = bytes[4] & 0x0F
            errorCode = bytes[5]
            params = Array(bytes.dropFirst(6))
        } else {
            isError = false
            featureIndex = bytes[2]
            function = bytes[3] >> 4
            softwareID = bytes[3] & 0x0F
            errorCode = nil
            params = Array(bytes.dropFirst(4))
        }
    }
}
