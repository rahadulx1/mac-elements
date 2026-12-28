import AppKit
import CursorKit

private let arrow = "com.apple.coregraphics.Arrow", arrowS = "com.apple.coregraphics.ArrowS"
private let iBeam = "com.apple.coregraphics.IBeam", hand = "com.apple.cursor.13"

private func cursor(_ w: Int, _ h: Int, hot: CGFloat = 4, frames: Int = 1) -> CursorImage {
    let ctx = CGContext(data: nil, width: w, height: h * frames, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
    return CursorImage(size: CGSize(width: w, height: h), hotSpot: CGPoint(x: hot, y: hot), frames: frames,
                       frameDuration: 0.5, images: [ctx.makeImage()!])
}

/// Behaves like macOS 27: the arrow's two names share one picture, and only numbered pointers can be unregistered.
private final class FakeSystem: CursorSystem {
    var table: [String: CursorImage]
    var refuse: String?
    private let stock: [String: CursorImage]
    init() {
        stock = [arrow: cursor(28, 40), iBeam: cursor(23, 22), hand: cursor(32, 32)]
        table = stock
    }
    private func key(_ n: String) -> String { n.hasSuffix("S") ? String(n.dropLast()) : n }
    func current(_ name: String) -> CursorImage? { table[key(name)] }
    func register(_ name: String, _ c: CursorImage) -> Bool {
        if name == refuse { return false }
        table[key(name)] = c
        return true
    }
    func unregisterNumbered() {
        for n in table.keys where n.hasPrefix("com.apple.cursor.") { table[n] = nil }
    }
    func stock(_ name: String) -> CursorImage? { name.hasPrefix("com.apple.cursor.") ? stock[name] : nil }
    func resetLikeMacOS() { table = stock }
    func width(_ n: String) -> CGFloat? { table[n]?.size.width }
}

private let ogSet = CursorSet(cursors: [arrow: cursor(17, 23), iBeam: cursor(9, 18), hand: cursor(30, 30)])

private func tempFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("cursor-\(UUID().uuidString)/backup.plist")
}

func cursorSetTests() {
    test("a set survives saving and loading") {
        let set = CursorSet(cursors: [arrow: cursor(17, 23), hand: cursor(24, 24, hot: 4.5, frames: 6)])
        let back = CursorSet(data: try set.data())
        expectEqual(back?.cursors.count, 2)
        expectEqual(back?.cursors[hand]?.frames, 6)
        expectEqual(back?.cursors[hand]?.hotSpot.x, 4.5)
        expectEqual(back?.cursors[hand]?.frameDuration, 0.5)
        expectEqual(back?.cursors[hand]?.images.first?.height, 144)
    }
    test("damaged data is refused, damaged entries are skipped") {
        expect(CursorSet(data: Data("nonsense".utf8)) == nil)
        let bad: [String: Any] = ["Cursors": [arrow: ["PointsWide": 17]]]
        let data = try PropertyListSerialization.data(fromPropertyList: bad, format: .binary, options: 0)
        expectEqual(CursorSet(data: data)?.cursors.count, 0)
    }
    test("the bundled Sequoia set is complete") {
        // Run from the package folder, as scripts/test.sh does.
        let set = CursorSet(data: try Data(contentsOf: URL(fileURLWithPath: "Resources/SequoiaCursors.plist")))
        expectEqual(set?.cursors.count, 43)
        expectEqual(set?.cursors[arrow]?.size, CGSize(width: 17, height: 23))
        expectEqual(set?.cursors[arrow]?.images.count, 4)
        expectEqual(set?.cursors[iBeam]?.size, CGSize(width: 9, height: 18))
        expect(set?.cursors.values.allSatisfy { c in
            c.images.contains { $0.width == Int(c.size.width) && $0.height == Int(c.size.height) * c.frames }
        } == true, "every pointer has a 1x picture holding all its frames")
    }
}

func cursorSwitcherTests() {
    test("apply replaces the pointers and restore brings the originals back") {
        let sys = FakeSystem(), s = CursorSwitcher(system: sys, set: ogSet, backup: tempFile())
        expect(!s.isApplied)
        expect(s.apply())
        expect(s.isApplied)
        expectEqual(sys.width(arrow), 17)
        expectEqual(sys.width(hand), 30)
        expect(s.restore())
        expectEqual(sys.width(arrow), 28)
        expectEqual(sys.width(iBeam), 23)
        // Must be registered again, not just removed: apps already open would show an arrow instead of the hand.
        expectEqual(sys.width(hand), 32)
    }
    test("applying twice doesn't save the replacement as the original") {
        let sys = FakeSystem(), s = CursorSwitcher(system: sys, set: ogSet, backup: tempFile())
        expect(s.apply() && s.apply())
        expect(s.restore())
        expectEqual(sys.width(arrow), 28)
    }
    test("a new process can restore from the saved copy") {
        let sys = FakeSystem(), file = tempFile()
        expect(CursorSwitcher(system: sys, set: ogSet, backup: file).apply())
        expect(CursorSwitcher(system: sys, set: ogSet, backup: file).restore())
        expectEqual(sys.width(arrow), 28)
    }
    test("restore without a saved copy reports that the arrow is still replaced") {
        let sys = FakeSystem()
        sys.table[arrow] = ogSet.cursors[arrow]
        let s = CursorSwitcher(system: sys, set: ogSet, backup: tempFile())
        expect(!s.restore())
    }
    test("restore leaves pointers alone that macOS already put back") {
        let sys = FakeSystem(), s = CursorSwitcher(system: sys, set: ogSet, backup: tempFile())
        sys.table[arrow] = cursor(40, 40)
        expect(s.restore())
        expectEqual(sys.width(arrow), 40)
    }
    test("notices when macOS puts its own pointers back") {
        let sys = FakeSystem(), s = CursorSwitcher(system: sys, set: ogSet, backup: tempFile())
        expect(s.apply())
        sys.resetLikeMacOS()
        expect(!s.isApplied)
        expect(s.apply() && s.isApplied)
    }
    test("a refusal is reported") {
        let sys = FakeSystem()
        sys.refuse = arrowS
        expect(!CursorSwitcher(system: sys, set: ogSet, backup: tempFile()).apply())
    }
}
