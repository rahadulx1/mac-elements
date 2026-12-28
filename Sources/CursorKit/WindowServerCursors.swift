import AppKit

/// The window server's pointer table. macOS has no public API for this, so the functions are looked up at run time
/// and `init` returns nil on a version that no longer has them.
public struct WindowServerCursors: CursorSystem {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Register = @convention(c) (Int32, UnsafePointer<CChar>, Bool, Bool, CGSize, CGPoint, Int, CGFloat,
                                                 CFArray, UnsafeMutablePointer<Int32>) -> Int32
    private typealias Copy = @convention(c) (Int32, UnsafePointer<CChar>, UnsafeMutablePointer<CGSize>,
                                             UnsafeMutablePointer<CGPoint>, UnsafeMutablePointer<Int>,
                                             UnsafeMutablePointer<CGFloat>,
                                             UnsafeMutablePointer<Unmanaged<CFArray>?>) -> Int32
    private typealias CopyStock = @convention(c) (Int32, Int32, UnsafeMutablePointer<Unmanaged<CFArray>?>,
                                                  UnsafeMutablePointer<CGSize>, UnsafeMutablePointer<CGPoint>,
                                                  UnsafeMutablePointer<Int>, UnsafeMutablePointer<CGFloat>) -> Int32
    private typealias UnregisterAll = @convention(c) (Int32) -> Int32

    private let connection: Int32
    private let registerImages: Register
    private let copyImages: Copy
    private let copyStock: CopyStock
    private let unregisterAll: UnregisterAll

    public init?() {
        func find<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
        }
        guard let main = find("CGSMainConnectionID", Connection.self),
              let register = find("CGSRegisterCursorWithImages", Register.self),
              let copy = find("CGSCopyRegisteredCursorImages", Copy.self),
              let copyStock = find("CoreCursorCopyImages", CopyStock.self),
              let unregister = find("CoreCursorUnregisterAll", UnregisterAll.self) else { return nil }
        connection = main()
        registerImages = register
        copyImages = copy
        self.copyStock = copyStock
        unregisterAll = unregister
    }

    public func current(_ name: String) -> CursorImage? {
        var size = CGSize.zero, hotSpot = CGPoint.zero, frames = 0, duration: CGFloat = 0
        var array: Unmanaged<CFArray>?
        let error = copyImages(connection, name, &size, &hotSpot, &frames, &duration, &array)
        guard let images = array?.takeRetainedValue() as? [CGImage], error == 0, !images.isEmpty else { return nil }
        return CursorImage(size: size, hotSpot: hotSpot, frames: frames, frameDuration: Double(duration), images: images)
    }

    public func register(_ name: String, _ c: CursorImage) -> Bool {
        var seed: Int32 = 0
        return registerImages(connection, name, true, true, c.size, c.hotSpot, c.frames, CGFloat(c.frameDuration),
                              c.images as CFArray, &seed) == 0
    }

    public func stock(_ name: String) -> CursorImage? {
        let prefix = "com.apple.cursor."
        guard name.hasPrefix(prefix), let number = Int32(name.dropFirst(prefix.count)) else { return nil }
        var size = CGSize.zero, hotSpot = CGPoint.zero, frames = 0, duration: CGFloat = 0
        var array: Unmanaged<CFArray>?
        let error = copyStock(connection, number, &array, &size, &hotSpot, &frames, &duration)
        guard let images = array?.takeRetainedValue() as? [CGImage], error == 0, !images.isEmpty else { return nil }
        return CursorImage(size: size, hotSpot: hotSpot, frames: frames, frameDuration: Double(duration), images: images)
    }

    public func unregisterNumbered() { _ = unregisterAll(connection) }
}
