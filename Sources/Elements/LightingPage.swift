import G102Kit
import SwiftUI

struct LightingPage: View {
    @ObservedObject private var c = LightingController.shared

    private static let modes: [(Mode, String)] = [
        (.solid, "Solid"), (.breathing, "Breathe"), (.cycle, "Cycle"), (.wave, "Wave"), (.custom, "Zones"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if c.permissionNeeded { permissionBox }
                if c.gHubRunning {
                    Label("G HUB is running and may override lighting", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let err = c.lastError { Text(err).font(.caption).foregroundStyle(.red) }
                Divider()
                Group {
                    Picker("Mode", selection: modeBinding) {
                        ForEach(Self.modes, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    colors
                    if [.breathing, .cycle, .wave].contains(c.state.mode) {
                        slider("Speed", value: $c.state.speed, icon: "hare")
                    }
                    slider("Brightness", value: $c.state.brightness, icon: "sun.max")
                }
                .disabled(c.isOff)
                .opacity(c.isOff ? 0.45 : 1)
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Reactions").font(.headline)
                    Toggle("Turn off when the screen locks or sleeps", isOn: $c.offWhenLocked)
                    Toggle("Breathe red when a battery is low", isOn: $c.redOnLowBattery)
                        .help("A connected Bluetooth device, or this Mac on battery, at or below the low battery level")
                    Toggle("Show CPU load (green → yellow → red)", isOn: $c.showCPULoad)
                    Text("Reactions show on the mouse without changing your saved lighting.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .disabled(c.isOff).opacity(c.isOff ? 0.45 : 1)
                Divider()
                presetsSection
                HStack { Button("Re-apply") { c.reapply() } }
            }
            .padding()
            .frame(maxWidth: 460, alignment: .leading)
        }
        .navigationTitle("Lighting")
        .onAppear { c.checkGHub() }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("G102 / G203 Lights").font(.headline)
                HStack(spacing: 4) {
                    Circle().fill(c.connected ? .green : .secondary).frame(width: 7, height: 7)
                    Text(c.connected ? "Mouse connected" : "Mouse not connected")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("Lights", isOn: Binding(get: { !c.isOff }, set: { c.setOff(!$0) }))
                .toggleStyle(.switch).labelsHidden()
        }
    }

    private var permissionBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("macOS needs Input Monitoring permission for Elements to talk to the mouse.").font(.caption)
            HStack {
                Button("Open Settings") { c.openInputMonitoringSettings() }
                Button("Relaunch") { c.relaunch() }
            }
        }
        .padding(8)
        .background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder private var colors: some View {
        switch c.state.mode {
        case .solid, .breathing:
            PaletteGrid(current: c.state.color(forZone: 0), pick: c.setColor, more: c.openColorPanel)
        case .custom:
            Toggle("Link zones", isOn: $c.state.linkZones)
            if !c.state.linkZones {
                HStack(spacing: 14) {
                    ForEach(0..<EffectEncoder.ledCount, id: \.self) { i in
                        VStack(spacing: 4) {
                            SwatchButton(color: c.state.color(forZone: i), selected: c.selectedZone == i, size: 30) {
                                c.selectedZone = i
                            }
                            Text("Zone \(i + 1)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            PaletteGrid(current: c.state.color(forZone: c.editingZone), pick: c.setColor, more: c.openColorPanel)
        default:
            EmptyView()
        }
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Presets").font(.subheadline.weight(.semibold))
            ForEach(c.presets) { p in
                HStack {
                    Button(p.name) { c.applyPreset(p.id) }.buttonStyle(.link)
                    Spacer()
                    Button { c.deletePreset(p.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Delete \(p.name)")
                }
            }
            HStack {
                TextField("Preset name", text: $c.presetName).textFieldStyle(.roundedBorder).onSubmit(save)
                Button("Save", action: save)
            }
        }
    }

    private func save() {
        c.savePreset(named: c.presetName)
        c.presetName = ""
    }

    private func slider(_ title: String, value: Binding<Double>, icon: String) -> some View {
        HStack {
            Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary).help(title)
            Slider(value: value, in: 0...1)
        }
    }

    private var modeBinding: Binding<Mode> {
        Binding(get: { c.state.mode == .off ? .solid : c.state.mode }, set: { c.state.mode = $0 })
    }
}
