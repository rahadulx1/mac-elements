import SwiftUI
import SystemStatsKit

/// Menu bar panel: a collapsible list of the devices picked on the Bluetooth page. Click a row to connect or
/// disconnect it.
struct BluetoothPanelSection: View {
    @ObservedObject var bt: BluetoothController

    var body: some View {
        CollapsibleSection(section: .bluetooth, title: "Bluetooth", summary: summary) { content }
            .onAppear { bt.watch(true) }
            .onDisappear { bt.watch(false) }
    }

    private var summary: String {
        if !bt.poweredOn { return "Off" }
        let n = bt.shownDevices.filter(\.connected).count
        return n == 0 ? "" : "\(n) connected"
    }

    @ViewBuilder private var content: some View {
        if bt.permissionDenied {
            Button("Allow Bluetooth access…") { bt.openPrivacySettings() }.font(.caption)
        } else if !bt.poweredOn {
            Button("Bluetooth is off. Open Settings…") { bt.openBluetoothSettings() }.font(.caption)
        } else if bt.shownDevices.isEmpty {
            Text("Pick devices to show here in Elements → Bluetooth.")
                .font(.caption2).foregroundStyle(.secondary)
        } else {
            VStack(spacing: 2) {
                ForEach(bt.shownDevices) { d in
                    DeviceRow(device: d, busy: bt.busy.contains(d.id)) { bt.toggle(d.id) }
                }
            }
        }
        if let e = bt.lastError {
            Text(e).font(.caption2).foregroundStyle(.red)
        }
    }
}

/// One device: icon, name, battery, connection state. The whole row is the button.
private struct DeviceRow: View {
    let device: BluetoothController.Device
    let busy: Bool
    let action: () -> Void
    @StateObject private var hover = Local(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: device.symbol)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(device.connected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.18))))
                    .foregroundStyle(device.connected ? Color.white : Color.primary)
                    .font(.system(size: 11))
                Text(device.name).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if let text = device.battery?.text {
                    BatteryLabel(text: text, level: device.battery?.lowest)
                }
                if busy {
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 16, height: 16)
                } else {
                    Text(device.connected ? "Connected" : "Connect")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover.value ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .onHover { hover.value = $0 }
        .help(device.connected ? "Disconnect \(device.name)" : "Connect \(device.name)")
    }
}

private struct BatteryLabel: View {
    let text: String
    let level: Int?

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            Text(text).monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle((level ?? 100) <= LowBatteryAlerts.shared.threshold ? Color.red : Color.secondary)
    }

    private var symbol: String {
        guard let l = level else { return "battery.100" }
        switch l {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

/// Main window: every paired device, with a switch for whether the menu bar panel shows it.
struct BluetoothPage: View {
    @ObservedObject private var bt = BluetoothController.shared
    @ObservedObject private var alerts = LowBatteryAlerts.shared
    @ObservedObject private var notifier = Notifier.shared

    var body: some View {
        Form {
            if bt.permissionDenied {
                Section {
                    HStack {
                        Text("Elements needs Bluetooth access to list your devices.")
                        Spacer()
                        Button("Open Settings") { bt.openPrivacySettings() }
                    }
                }
            } else if !bt.poweredOn {
                Section {
                    HStack {
                        Text("Bluetooth is off.")
                        Spacer()
                        Button("Open Bluetooth Settings") { bt.openBluetoothSettings() }
                    }
                }
            }
            Section {
                Toggle("Notify when a device's battery is low",
                       isOn: Binding(get: { alerts.enabled }, set: { alerts.setEnabled($0) }))
                Picker("Alert at", selection: Binding(get: { alerts.threshold }, set: { alerts.setThreshold($0) })) {
                    ForEach(LowBatteryAlerts.thresholds, id: \.self) { Text("\($0)%").tag($0) }
                }
                .disabled(!alerts.enabled)
                if alerts.enabled && notifier.denied {
                    HStack {
                        Text("Notifications are off for Elements.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Settings") { notifier.openSettings() }
                    }
                }
                HStack {
                    Spacer()
                    Button("Send test alert") { alerts.sendTest() }.disabled(!alerts.enabled)
                }
            } header: {
                Text("Low battery alerts")
            } footer: {
                Text("Checks connected devices every 5 minutes, and alerts once per device until it is charged again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                if bt.devices.isEmpty {
                    Text("No paired devices. Pair devices in System Settings → Bluetooth.")
                        .foregroundStyle(.secondary)
                }
                ForEach(bt.devices) { d in
                    HStack(spacing: 10) {
                        Image(systemName: d.symbol).frame(width: 22).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(d.name)
                            Text(detail(d)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(bt.busy.contains(d.id) ? "…" : (d.connected ? "Disconnect" : "Connect")) {
                            bt.toggle(d.id)
                        }
                        .disabled(bt.busy.contains(d.id) || !bt.poweredOn)
                        Menu {
                            Toggle("Auto-connect at startup and wake",
                                   isOn: Binding(get: { bt.isAutoConnect(d.id) }, set: { bt.setAutoConnect(d.id, $0) }))
                            Toggle("Battery in the menu bar",
                                   isOn: Binding(get: { bt.isMenuBarBattery(d.id) }, set: { bt.setMenuBarBattery(d.id, $0) }))
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Auto-connect and menu bar battery")
                        Toggle("Show in menu", isOn: Binding(get: { bt.isShown(d.id) }, set: { bt.setShown(d.id, $0) }))
                            .toggleStyle(.switch).labelsHidden()
                            .help("Show in the menu bar panel")
                    }
                }
                Toggle("Switch sound to headphones when they connect", isOn: $bt.switchAudio)
            } header: {
                Text("Paired devices")
            } footer: {
                Text("Switched-on devices appear under Bluetooth in the menu bar panel, where clicking one connects or disconnects it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let e = bt.lastError {
                Text(e).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Bluetooth")
        .onAppear { bt.watch(true) }
        .onDisappear { bt.watch(false) }
    }

    private func detail(_ d: BluetoothController.Device) -> String {
        var parts = [d.connected ? "Connected" : "Not connected"]
        if let t = d.battery?.text { parts.append("Battery \(t)") }
        if bt.isAutoConnect(d.id) { parts.append("Auto-connect") }
        if bt.isMenuBarBattery(d.id) { parts.append("In menu bar") }
        return parts.joined(separator: " · ")
    }
}
