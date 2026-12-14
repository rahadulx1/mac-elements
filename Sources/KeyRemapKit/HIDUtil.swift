import Foundation

public struct Keyboard: Hashable, Sendable {
    public let vendor: Int
    public let product: Int
    public let name: String
    public let isApple: Bool
    public var matching: String { "{\"VendorID\":\(vendor),\"ProductID\":\(product)}" }
}

/// Thin wrapper around `/usr/bin/hidutil` (per-device key remapping).
public enum HIDUtil {
    private static let appleVendors: Set<Int> = [0x05AC, 0x004C]
    public static let clearJSON = "{\"UserKeyMapping\":[]}"

    public static func mappingJSON(_ pairs: [KeyPair]) -> String {
        guard !pairs.isEmpty else { return clearJSON }
        let items = pairs.map {
            "{\"HIDKeyboardModifierMappingSrc\":\($0.src),\"HIDKeyboardModifierMappingDst\":\($0.dst)}"
        }
        return "{\"UserKeyMapping\":[\(items.joined(separator: ","))]}"
    }

    /// External (non-built-in) keyboards listed in the "Services:" section of `hidutil list`.
    public static func parseKeyboards(_ output: String) -> [Keyboard] {
        var result: [Keyboard] = []
        var seen = Set<String>()
        var inServices = false
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("Services:") { inServices = true; continue }
            if line.hasPrefix("Devices:") { break }
            guard inServices, !line.hasPrefix("VendorID") else { continue }
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard cols.count >= 9,
                  let vendor = Int(cols[0].replacingOccurrences(of: "0x", with: ""), radix: 16),
                  let product = Int(cols[1].replacingOccurrences(of: "0x", with: ""), radix: 16)
            else { continue }
            let builtIn = cols.last == "1"
            if builtIn || vendor == 0 { continue }
            let isApple = appleVendors.contains(vendor)
            let key = "\(vendor):\(product)"
            if seen.contains(key) { continue }
            seen.insert(key)
            var name = cols.count > 10 ? cols[8..<(cols.count - 2)].joined(separator: " ") : "Keyboard"
            if isApple && name == "Keyboard" { name = "Apple Keyboard" }
            // Mice (e.g. the G102) expose a keyboard-type HID interface too; they aren't keyboards.
            let lower = name.lowercased()
            if lower.contains("mouse") && !lower.contains("keyboard") { seen.remove(key); continue }
            result.append(Keyboard(vendor: vendor, product: product, name: name, isApple: isApple))
        }
        return result
    }

    @discardableResult
    public static func run(_ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    public static func externalKeyboards() -> [Keyboard] {
        parseKeyboards(run(["list", "--matching", "keyboard"]))
    }

    public static func apply(_ pairs: [KeyPair], to keyboard: Keyboard) {
        run(["property", "--matching", keyboard.matching, "--set", mappingJSON(pairs)])
    }

    public static func clear(_ keyboard: Keyboard) {
        run(["property", "--matching", keyboard.matching, "--set", clearJSON])
    }
}
