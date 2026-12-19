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
    /// Devices reconnected at startup and after sleep.
    @Published private(set) var autoConnect: Set<String>
    /// Devices whose battery shows in the menu bar.
    @Published private(set) var menuBarBattery: Set<String>
    /// Connecting headphones or a speaker also makes it the sound output.
    @Published var switchAudio: Bool { didSet { defaults.set(switchAudio, forKey: Keys.switchAudio) } }
    /// Menu bar battery readings: (device symbol, "45%").
    @Published private(set) var menuBarItems: [StatsController.LabelItem] = []

    private enum Keys {
        static let shown = "bluetooth.shownDevices", autoConnect = "bluetooth.autoConnect"
        static let menuBarBattery = "bluetooth.menuBarBattery", switchAudio = "bluetooth.switchAudio"
    }
    private var backgroundTimer: Timer?
    private let defaults = UserDefaults.standard
    private var watchers = 0
    private var timer: Timer?
    private var profilerBattery: [String: BluetoothBattery] = [:]
    private var lastProfilerRun = Date.distantPast
    private var profilerRunning = false

    private init() {
        shown = Set(defaults.stringArray(forKey: Keys.shown) ?? [])
        autoConnect = Set(defaults.stringArray(forKey: Keys.autoConnect) ?? [])
        menuBarBattery = Set(defaults.stringArray(forKey: Keys.menuBarBattery) ?? [])
        switchAudio = defaults.object(forKey: Keys.switchAudio) as? Bool ?? true
    }

    /// App launch: auto-connect now and after every wake; start the background battery reads if needed.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { self.connectAutoDevices() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            // Bluetooth needs a few seconds after wake before connections succeed.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { MainActor.assumeIsolated { self?.connectAutoDevices() } }
        }
        updateBackgroundTimer()
    }

    func isAutoConnect(_ id: String) -> Bool { autoConnect.contains(id) }
    func setAutoConnect(_ id: String, _ on: Bool) {
        if on { autoConnect.insert(id) } else { autoConnect.remove(id) }
        defaults.set(Array(autoConnect).sorted(), forKey: Keys.autoConnect)
    }

    func isMenuBarBattery(_ id: String) -> Bool { menuBarBattery.contains(id) }
    func setMenuBarBattery(_ id: String, _ on: Bool) {
        if on { menuBarBattery.insert(id) } else { menuBarBattery.remove(id) }
        defaults.set(Array(menuBarBattery).sorted(), forKey: Keys.menuBarBattery)
        updateBackgroundTimer()
        refresh()
    }

    /// Battery levels change over minutes: one read every 5 minutes serves the alerts and the menu bar.
    func updateBackgroundTimer() {
        let needed = LowBatteryAlerts.shared.enabled || !menuBarBattery.isEmpty || LightingController.shared.redOnLowBattery
        if needed, backgroundTimer == nil {
            let t = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshInBackground() }
            }
            t.tolerance = 60
            RunLoop.main.add(t, forMode: .common)
            backgroundTimer = t
            refreshInBackground()
        } else if !needed {
            backgroundTimer?.invalidate()
            backgroundTimer = nil
            if !menuBarItems.isEmpty { menuBarItems = [] }
        }
    }

    private func connectAutoDevices() {
        guard !autoConnect.isEmpty,
              IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON else { return }
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let targets = paired.filter { d in
            d.addressString.map { autoConnect.contains(BluetoothBattery.normalize(address: $0)) } ?? false && !d.isConnected()
        }
        for d in targets {
            if let raw = d.addressString { toggle(BluetoothBattery.normalize(address: raw)) }
        }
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

    /// The low-battery check's periodic read. Skipped while a view is watching: that poll already runs.
    func refreshInBackground() {
        if watchers == 0 { refresh() }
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
        LowBatteryAlerts.shared.check(list)
        let limit = LowBatteryAlerts.shared.threshold
        let mac = MacBattery.read()
        let low = list.contains { $0.connected && ($0.battery?.lowest ?? 100) <= limit }
            || (mac.map { $0.percent <= limit && !$0.charging && !$0.onAC } ?? false)
        LightingController.shared.setLowBattery(low)
        let items = list.filter { menuBarBattery.contains($0.id) && $0.connected }.compactMap { d -> StatsController.LabelItem? in
            guard let level = d.battery?.lowest else { return nil }
            return StatsController.LabelItem(metric: nil, symbol: d.symbol, text: "\(level)%")
        }
        if items != menuBarItems { menuBarItems = items }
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
                    } else if !wasConnected, self.switchAudio, box.isAudio {
                        Self.selectOutput(named: name)
                    }
                    self.refresh()
                }
            }
        }
    }

    /// The headphones' output appears a moment after the Bluetooth link: retry for up to 10 seconds.
    private static func selectOutput(named name: String, attempt: Int = 0) {
        if AudioOutput.select(named: name) || attempt >= 10 { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { selectOutput(named: name, attempt: attempt + 1) }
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
    let isAudio: Bool
    init(_ d: IOBluetoothDevice) {
        device = d
        isAudio = d.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio)
            || (d.name ?? "").lowercased().contains("airpods")
    }
}
