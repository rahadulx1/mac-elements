import Foundation
import IOKit

// Layout of AppleSMC's `SMCKeyData_t` (80 bytes). The explicit pad keeps `keyInfo` at C's 12-byte size.
struct SMCVersion { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
struct SMCPLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
struct SMCKeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0, pad: (UInt8, UInt8, UInt8) = (0, 0, 0) }
typealias SMCBytes = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                      UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)
struct SMCParam {
    var key: UInt32 = 0
    var vers = SMCVersion()
    var pLimit = SMCPLimit()
    var keyInfo = SMCKeyInfo()
    var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

/// Read-only access to the System Management Controller (no root needed for these keys).
public enum SMC {
    public static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch type {
        case "flt " where bytes.count >= 4:
            return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case "sp78" where bytes.count >= 2:
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        default:
            return nil
        }
    }

    public final class Reader {
        private var connection: io_connect_t = 0
        private var infoCache: [UInt32: SMCKeyInfo] = [:]

        public init?() {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
            guard service != 0 else { return nil }
            defer { IOObjectRelease(service) }
            guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        }

        deinit { IOServiceClose(connection) }

        private func call(_ input: inout SMCParam) -> SMCParam? {
            var output = SMCParam()
            var size = MemoryLayout<SMCParam>.size
            let r = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCParam>.size, &output, &size)
            return r == KERN_SUCCESS && output.result == 0 ? output : nil
        }

        /// Value of a numeric SMC key ("PSTR", "Tp01", ...), or nil when the key is missing or not numeric.
        public func value(_ key: String) -> Double? {
            let code = SMC.fourCC(key)
            // A key's size and type never change: look them up once, so each later read is one call, not two.
            let keyInfo: SMCKeyInfo
            if let cached = infoCache[code] {
                keyInfo = cached
            } else {
                var info = SMCParam()
                info.key = code
                info.data8 = 9 // read key info
                guard let meta = call(&info) else { return nil }
                keyInfo = meta.keyInfo
                infoCache[code] = keyInfo
            }
            var read = SMCParam()
            read.key = code
            read.keyInfo.dataSize = keyInfo.dataSize
            read.data8 = 5 // read bytes
            guard let out = call(&read) else { return nil }
            let t = keyInfo.dataType
            let type = String(decoding: [UInt8(t >> 24), UInt8((t >> 16) & 255), UInt8((t >> 8) & 255), UInt8(t & 255)], as: UTF8.self)
            let bytes = withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(keyInfo.dataSize))) }
            return SMC.decode(type: type, bytes: bytes)
        }
    }
}
