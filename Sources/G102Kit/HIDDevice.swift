import Foundation
import IOKit.hid

public enum G102Error: Error, CustomStringConvertible {
    case notConnected, timeout, hidpp(UInt8), unsupported, io(Int32)
    public var description: String {
        switch self {
        case .notConnected: return "Mouse not connected"
        case .timeout: return "Mouse did not answer"
        case .hidpp(let c): return "Mouse rejected command (HID++ error \(c))"
        case .unsupported: return "Mouse does not support RGB effects"
        case .io(let r): return String(format: "HID I/O error 0x%08X", r)
        }
    }
}

/// Watches for the G102 LIGHTSYNC HID++ interface. All callbacks run on the main run loop.
public final class G102Monitor: @unchecked Sendable {
    public static let vendorID = 0x046D
    public static let notPermitted: Int32 = Int32(bitPattern: 0xE00002E2)
    public static let productIDs = [0xC092] // G102 / G203 LIGHTSYNC

    public var onConnect: ((G102Session) -> Void)?
    public var onDisconnect: (() -> Void)?
    /// Called when the mouse is present but can't be opened (e.g. Input Monitoring not granted).
    public var onOpenFailed: ((Int32) -> Void)?
    public private(set) var session: G102Session?

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    public init() {}

    public func start() {
        let matches: [[String: Any]] = Self.productIDs.map {
            [kIOHIDVendorIDKey: Self.vendorID, kIOHIDProductIDKey: $0,
             kIOHIDDeviceUsagePageKey: 0xFF00, kIOHIDDeviceUsageKey: 0x02]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<G102Monitor>.fromOpaque(ctx!).takeUnretainedValue().attach(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<G102Monitor>.fromOpaque(ctx!).takeUnretainedValue().detach(device)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func attach(_ device: IOHIDDevice) {
        guard session == nil else { return }
        let r = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard r == kIOReturnSuccess else { onOpenFailed?(r); return }
        let s = G102Session(device: device)
        session = s
        onConnect?(s)
    }

    private func detach(_ device: IOHIDDevice) {
        guard let s = session, s.device === device else { return }
        s.invalidate()
        session = nil
        onDisconnect?()
    }
}

/// One open HID++ channel to the mouse. Not thread-safe: use from the main thread only.
public final class G102Session: @unchecked Sendable {
    let device: IOHIDDevice
    private static let bufferSize = 64
    private let inputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: G102Session.bufferSize)
    private var pending: [[UInt8]] = []
    private var valid = true
    private var featureCache: [UInt16: UInt8?] = [:]
    /// Index of 0x8110 once known; spy notifications on it go to `onSpyMask`.
    var spyFeatureIndex: UInt8?
    /// Called (asynchronously, on main) with the pressed-buttons mask from Button Spy notifications.
    public var onSpyMask: ((UInt16) -> Void)?

    /// `device` must already be opened.
    init(device: IOHIDDevice) {
        self.device = device
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, inputBuffer, Self.bufferSize, { ctx, _, _, _, _, report, length in
            let s = Unmanaged<G102Session>.fromOpaque(ctx!).takeUnretainedValue()
            guard s.valid else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            if let r = HIDPPResponse(bytes), !r.isError, r.softwareID == 0, r.function == 0,
               let spy = s.spyFeatureIndex, r.featureIndex == spy, r.params.count >= 2 {
                let mask = UInt16(r.params[0]) << 8 | UInt16(r.params[1])
                DispatchQueue.main.async { s.onSpyMask?(mask) }
                return
            }
            s.pending.append(bytes)
        }, ctx)
        // The manager already schedules matched devices on the main run loop.
    }

    /// Stops callbacks into this session and closes the device. Safe to call more than once.
    func invalidate() {
        guard valid else { return }
        valid = false
        IOHIDDeviceRegisterInputReportCallback(device, inputBuffer, Self.bufferSize, nil, nil)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    deinit {
        invalidate()
        inputBuffer.deallocate()
    }

    /// Sends a long HID++ request and waits (pumping the run loop) for its reply.
    @discardableResult
    public func request(featureIndex: UInt8, function: UInt8, params: [UInt8] = [],
                        timeout: TimeInterval = 0.5) throws -> HIDPPResponse {
        guard valid else { throw G102Error.notConnected }
        pending.removeAll()
        let packet = HIDPPPacket.long(featureIndex: featureIndex, function: function, params: params)
        let r = packet.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(packet[0]), $0.baseAddress!, $0.count)
        }
        guard r == kIOReturnSuccess else {
            if r == kIOReturnNotAttached || r == kIOReturnNoDevice { throw G102Error.notConnected }
            throw G102Error.io(r)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            while !pending.isEmpty {
                guard let resp = HIDPPResponse(pending.removeFirst()),
                      resp.featureIndex == featureIndex, resp.function == function,
                      resp.softwareID == HIDPPPacket.softwareID else { continue }
                if resp.isError { throw G102Error.hidpp(resp.errorCode ?? 0) }
                return resp
            }
            CFRunLoopRunInMode(.defaultMode, 0.005, true)
            guard valid else { throw G102Error.notConnected }
        }
        throw G102Error.timeout
    }

    /// Looks up a feature's index via the root feature (0x0000). nil = not supported.
    public func featureIndex(for id: UInt16) throws -> UInt8? {
        if let cached = featureCache[id] { return cached }
        let resp = try request(featureIndex: 0, function: 0, params: [UInt8(id >> 8), UInt8(id & 0xFF)])
        let idx: UInt8? = resp.params[0] == 0 ? nil : resp.params[0]
        featureCache[id] = idx
        return idx
    }
}
