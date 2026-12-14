import Foundation
import G102Kit

let args = Array(CommandLine.arguments.dropFirst())
let monitor = G102Monitor()
var done = false

func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }

func parseColor(_ s: String) -> RGB {
    let v = UInt32(s.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
    return RGB(r: UInt8(v >> 16 & 0xFF), g: UInt8(v >> 8 & 0xFF), b: UInt8(v & 0xFF))
}

func run(_ s: G102Session) throws {
    switch args.first ?? "info" {
    case "raw": // raw <featureIndex> <function> [param bytes...] (hex)
        let n = args.dropFirst().map { UInt8($0, radix: 16)! }
        let r = try s.request(featureIndex: n[0], function: n[1], params: Array(n.dropFirst(2)))
        print(hex(r.params))
    case "listen": // listen [seconds] — host mode + Button Spy; prints DPI presses
        let secs = args.count > 1 ? Double(args[1]) ?? 10 : 10
        s.onSpyMask = { mask in print(MouseButton.pressedInSpyMask(mask).contains(.dpi) ? "dpi down" : "up") }
        try s.setButtonSpy(true)
        print("listening for \(Int(secs))s — press DPI")
        fflush(stdout)
        let end = Date().addingTimeInterval(secs)
        while Date() < end { CFRunLoopRunInMode(.defaultMode, 0.05, true) }
        try s.setButtonSpy(false)
        print("stopped")
    case "feat": // feat <featureID hex>
        let id = UInt16(args[1], radix: 16)!
        print(try s.featureIndex(for: id).map { String(format: "index 0x%02X", $0) } ?? "not supported")
    case "info":
        for (name, id) in [("RGB Effects", G102Session.rgbEffectsFeature), ("Per-Key Lighting", G102Session.perKeyFeature)] {
            let idx = try s.featureIndex(for: id)
            print(String(format: "%@ 0x%04X: ", name, id) + (idx.map { String(format: "index 0x%02X", $0) } ?? "not supported"))
        }
        print("zones: \(try s.zoneCount())")
    case "solid", "breathe", "cycle", "wave", "zones", "off":
        let colors = args.dropFirst().map(parseColor)
        let mode: Mode = ["solid": .solid, "breathe": .breathing, "cycle": .cycle, "wave": .wave, "zones": .custom, "off": .off][args[0]]!
        let st = LightingState(mode: mode, zoneColors: colors.isEmpty ? LightingState.default.zoneColors : colors,
                               linkZones: mode != .custom, speed: 0.6, brightness: 1)
        try s.apply(st)
        print("ok")
    default:
        print("usage: g102ctl info | solid RRGGBB | breathe RRGGBB | cycle | wave | zones RRGGBB RRGGBB RRGGBB | off | raw IDX FN [bytes] | feat ID")
    }
}

monitor.onConnect = { s in
    do { try run(s) } catch { print("error: \(error)"); exit(2) }
    done = true
}
monitor.onOpenFailed = { r in
    print(r == G102Monitor.notPermitted
          ? "Input Monitoring permission needed for this terminal (System Settings → Privacy & Security)"
          : String(format: "Could not open mouse: 0x%08X", r))
    exit(3)
}
monitor.start()
let deadline = Date().addingTimeInterval(2)
while !done && Date() < deadline { CFRunLoopRunInMode(.defaultMode, 0.05, true) }
if !done { print("Mouse not connected"); exit(1) }
