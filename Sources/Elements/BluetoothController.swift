import AppKit
import CoreBluetooth
import IOBluetooth
import IOKit
import SystemStatsKit

/// Paired Bluetooth devices for the menu bar panel and the Bluetooth page: connection state, battery,
/// connect/disconnect, and which devices the panel shows. Polls only while something is watching.
@MainActor
final class BluetoothController: ObservableObject {
    static let shared = BluetoothController()

    struct Device: Identifiable, Equatable {
        var id: String            // normalized address
        var name: String
        var connected: Bool
        var symbol: String
        var battery: BluetoothBattery?
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var poweredOn = true
    @Published private(set) var permissionDenied = false
    /// Addresses being connected or disconnected (spinner).
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var lastError: String?
    /// Devices shown in the menu bar panel.
    @Published private(set) var shown: Set<String>
    /// The panel section is expanded (collapsed by default, remembered).
    @Published var expanded: Bool { didSet { defaults.set(expanded, forKey: Keys.expanded) } }

    private enum Keys {
        static let shown = "bluetooth.shownDevices"
        static let expanded = "bluetooth.expanded"
    }
    private let defaults = UserDefaults.standard
    private var watchers = 0
    private var timer: Timer?
    private var profilerBattery: [String: BluetoothBattery] = [:]
    private var lastProfilerRun = Date.distantPast
    private var profilerRunning = false

    private init() {
        shown = Set(defaults.stringArray(forKey: Keys.shown) ?? [])
        expanded = defaults.bool(forKey: Keys.expanded)
    }

    var shownDevices: [Device] { devices.filter { shown.contains($0.id) } }

    func isShown(_ id: String) -> Bool { shown.contains(id) }

    func setShown(_ id: String, _ on: Bool) {
        if on { shown.insert(id) } else { shown.remove(id) }
        defaults.set(Array(shown).sorted(), forKey: Keys.shown)
    }

    // MARK: - Watching

    /// Call from onAppear/onDisappear of every view that shows devices.
    func watch(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        if watchers > 0, timer == nil {
            refresh()
            let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            t.tolerance = 1
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if watchers == 0 {
            timer?.invalidate()
            timer = nil
        }
    }

    func refresh() {
        // Assign only on change: every @Published assignment re-renders the whole panel.
        let denied = CBManager.authorization == .denied || CBManager.authorization == .restricted
        if denied != permissionDenied { permissionDenied = denied }
        let on = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
        if on != poweredOn { poweredOn = on }
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let hid = Self.hidBatteryLevels()
        var list: [Device] = []
        var seen: Set<String> = []
        for d in paired {
            guard let raw = d.addressString else { continue }
            let id = BluetoothBattery.normalize(address: raw)
            guard seen.insert(id).inserted else { continue }
            var battery: BluetoothBattery?
            if let level = hid[id] { battery = BluetoothBattery(main: level) }
            else if let b = profilerBattery[id] { battery = b }
            list.append(Device(id: id, name: d.name ?? d.nameOrAddress ?? raw, connected: d.isConnected(),
                               symbol: Self.symbol(for: d), battery: battery))
        }
        // Connected first, then by name.
        list.sort { a, b in
            if a.connected != b.connected { return a.connected }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        if list != devices { devices = list }
        refreshProfilerBatteryIfNeeded(missing: list.contains { $0.connected && $0.battery == nil })
    }

    // MARK: - Connect / disconnect

    func toggle(_ id: String) {
        guard !busy.contains(id),
              let device = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [])
                .first(where: { $0.addressString.map(BluetoothBattery.normalize(address:)) == id })
        else { return }
        busy.insert(id)
        if lastError != nil { lastError = nil }
        let wasConnected = device.isConnected()
        let name = device.name ?? id
        let box = DeviceBox(device)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = wasConnected ? box.device.closeConnection() : box.device.openConnection()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.busy.remove(id)
                    if result != kIOReturnSuccess {
                        self.lastError = wasConnected ? "Couldn't disconnect \(name)."
                            : "Couldn't connect \(name). Is it on and nearby?"
                    }
                    self.refresh()
                }
            }
        }
    }

    func openBluetoothSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
    }

    // MARK: - Battery

    /// `BatteryPercent` of Bluetooth HID devices (Magic Mouse, Keyboard, Trackpad), by normalized address. Instant.
    nonisolated static func hidBatteryLevels() -> [String: Int] {
        var out: [String: Int] = [:]
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"),
                                           &iter) == KERN_SUCCESS else { return out }
        defer { IOObjectRelease(iter) }
        while case let service = IOIteratorNext(iter), service != 0 {
            defer { IOObjectRelease(service) }
            func prop(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if let level = prop("BatteryPercent") as? Int, let addr = prop("DeviceAddress") as? String {
                out[BluetoothBattery.normalize(address: addr)] = level
            }
        }
        return out
    }

    /// Headphones and others report battery only through `system_profiler` (about a second), so it runs in the
    /// background, at most once a minute, while a connected device has no level yet (or every 5 minutes anyway).
    private func refreshProfilerBatteryIfNeeded(missing: Bool) {
        let age = Date().timeIntervalSince(lastProfilerRun)
        guard !profilerRunning, (missing && age > 60) || age > 300 else { return }
        profilerRunning = true
        lastProfilerRun = Date()
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            var parsed: [String: BluetoothBattery] = [:]
            if (try? p.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                parsed = BluetoothBattery.parseSystemProfiler(data)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.profilerRunning = false
                    self.profilerBattery = parsed
                    self.refresh()
                }
            }
        }
    }

    // MARK: - Icons

    private static func symbol(for d: IOBluetoothDevice) -> String {
        let major = d.deviceClassMajor
        let minor = d.deviceClassMinor
        let name = (d.name ?? "").lowercased()
        if name.contains("airpods") { return "airpods" }
        switch major {
        case BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio):
            return name.contains("speaker") ? "hifispeaker" : "headphones"
        case BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorPeripheral):
            // Minor bits 0x10 keyboard, 0x20 pointing device.
            if minor & 0x10 != 0 { return "keyboard" }
            if minor & 0x20 != 0 { return name.contains("trackpad") ? "rectangle.and.hand.point.up.left" : "computermouse" }
            if minor & 0x0F == 0x01 || minor & 0x0F == 0x02 { return "gamecontroller" }
            return "keyboard"
        case BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorPhone): return "iphone"
        case BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorComputer): return "laptopcomputer"
        default:
            if name.contains("mouse") { return "computermouse" }
            if name.contains("keyboard") || name.contains("kb") { return "keyboard" }
            if name.contains("buds") || name.contains("headphone") { return "headphones" }
            return "dot.radiowaves.left.and.right"
        }
    }
}

/// Carries an IOBluetoothDevice to the background queue for the blocking connect/disconnect call.
private final class DeviceBox: @unchecked Sendable {
    let device: IOBluetoothDevice
    init(_ d: IOBluetoothDevice) { device = d }
}
