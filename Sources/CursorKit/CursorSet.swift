import AppKit

/// One system pointer: its picture at several resolutions, with animation frames stacked top to bottom.
public struct CursorImage {
    public var size: CGSize
    /// The click point, from the top-left corner.
    public var hotSpot: CGPoint
    public var frames: Int
    public var frameDuration: Double
    public var images: [CGImage]

    public init(size: CGSize, hotSpot: CGPoint, frames: Int, frameDuration: Double, images: [CGImage]) {
        self.size = size
        self.hotSpot = hotSpot
        self.frames = frames
        self.frameDuration = frameDuration
        self.images = images
    }

    /// Same size, click point and frames. Enough to tell two versions of a system pointer apart without comparing pixels.
    public func hasSameShape(as o: CursorImage) -> Bool {
        abs(size.width - o.size.width) < 0.01 && abs(size.height - o.size.height) < 0.01
            && abs(hotSpot.x - o.hotSpot.x) < 0.01 && abs(hotSpot.y - o.hotSpot.y) < 0.01 && frames == o.frames
    }
}

/// Pointers by system name, in the property list layout Mousecape uses.
public struct CursorSet {
    public var cursors: [String: CursorImage]

    public init(cursors: [String: CursorImage] = [:]) { self.cursors = cursors }

    /// nil when the data isn't a cursor file. Entries that can't be read are left out.
    public init?(data: Data) {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entries = root["Cursors"] as? [String: [String: Any]] else { return nil }
        cursors = entries.compactMapValues { e in
            func number(_ key: String) -> Double? { (e[key] as? NSNumber)?.doubleValue }
            guard let w = number("PointsWide"), let h = number("PointsHigh"), w > 0, h > 0,
                  let x = number("HotSpotX"), let y = number("HotSpotY"),
                  let frames = (e["FrameCount"] as? NSNumber)?.intValue, frames > 0,
                  let reps = e["Representations"] as? [Data] else { return nil }
            let images = reps.compactMap { NSBitmapImageRep(data: $0)?.cgImage }
            guard !images.isEmpty else { return nil }
            return CursorImage(size: CGSize(width: w, height: h), hotSpot: CGPoint(x: x, y: y), frames: frames,
                               frameDuration: number("FrameDuration") ?? 0, images: images)
        }
    }

    public func data() throws -> Data {
        let entries = cursors.mapValues { c -> [String: Any] in
            ["PointsWide": Double(c.size.width), "PointsHigh": Double(c.size.height),
             "HotSpotX": Double(c.hotSpot.x), "HotSpotY": Double(c.hotSpot.y),
             "FrameCount": c.frames, "FrameDuration": c.frameDuration,
             "Representations": c.images.compactMap { NSBitmapImageRep(cgImage: $0).tiffRepresentation(using: .lzw, factor: 0) }]
        }
        return try PropertyListSerialization.data(fromPropertyList: ["Cursors": entries], format: .binary, options: 0)
    }
}
