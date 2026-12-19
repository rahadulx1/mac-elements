import SwiftUI

struct GeneralPage: View {
    @ObservedObject private var keys = KeyEngine.shared
    @ObservedObject private var login = LaunchAtLogin.shared
    @ObservedObject private var lights = LightingController.shared
    @StateObject private var ax = Local(AXIsProcessTrusted())
    @StateObject private var dock = Local(WindowController.alwaysInDock)
    @ObservedObject private var hotkeys = HotKeys.shared
    @ObservedObject private var alerts = SystemAlerts.shared
    @ObservedObject private var updates = UpdateChecker.shared
    @ObservedObject private var notifier = Notifier.shared
    @ObservedObject private var clip = ClipboardHistory.shared
    @StateObject private var capture = KeyCapture()
    @StateObject private var recording = Local<HotKeys.Action?>(nil)

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: $login.isEnabled)
                Picker("Show in Dock", selection: Binding(get: { dock.value }, set: { dock.value = $0; WindowController.alwaysInDock = $0 })) {
                    Text("While the window is open").tag(false)
                    Text("Always").tag(true)
                }
                if let e = login.lastError { Text(e).font(.caption).foregroundStyle(.red) }
            }
            Section {
                ForEach(HotKeys.Action.allCases) { a in
                    HStack {
                        Text(a.title)
                        Spacer()
                        if hotkeys.failed.contains(a) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                .help("Another app already uses this shortcut")
                        }
                        Button(capture.capturing && recording.value == a ? (capture.hint ?? "Press…") : (hotkeys.shortcuts[a]?.title ?? "None")) {
                            recording.value = a
                            capture.begin(.shortcut) { result in
                                if case .shortcut(let code, let mods) = result, !mods.isEmpty {
                                    hotkeys.set(a, HotKeys.Shortcut(keyCode: code, modifiers: mods))
                                }
                                recording.value = nil
                            }
                        }
                        .help("Click, then press the new shortcut (it needs at least one of ⌘ ⌥ ⌃ ⇧)")
                        Button { hotkeys.set(a, nil) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("No shortcut")
                            .disabled(hotkeys.shortcuts[a] == nil)
                    }
                }
            } header: {
                Text("Shortcuts")
            }
            Section {
                Toggle("Keep a history of copied text", isOn: Binding(get: { clip.enabled }, set: { clip.setEnabled($0) }))
                Picker("Forget items after", selection: Binding(get: { clip.forgetAfter ?? 0 }, set: { clip.setForgetAfter($0 == 0 ? nil : $0) })) {
                    ForEach(ClipboardHistory.forgetOptions, id: \.title) { Text($0.title).tag($0.minutes ?? 0) }
                }
                .disabled(!clip.enabled)
                HStack {
                    Text("\(clip.items.count) item(s) kept").foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear now") { clip.clear() }.disabled(clip.items.isEmpty)
                }
            } header: {
                Text("Clipboard history")
            } footer: {
                Text("Kept in memory only, never saved to disk; items from password managers are skipped. Hold \(hotkeys.shortcuts[.pasteHistory]?.title ?? "the paste shortcut") and press V again to go to older items, release to paste. While the history is on, ⌥V no longer types √ (change the shortcut above if you need it).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Your Mac stays above 90% CPU for 3 minutes", isOn: Binding(get: { alerts.cpuAlert }, set: { alerts.setCPU($0) }))
                Toggle("Your Mac stays above 95 °C for 2 minutes", isOn: Binding(get: { alerts.heatAlert }, set: { alerts.setHeat($0) }))
                HStack {
                    Toggle("Free disk space is below", isOn: Binding(get: { alerts.diskAlert }, set: { alerts.setDisk($0) }))
                    Spacer()
                    Picker("", selection: Binding(get: { alerts.diskThresholdGB }, set: { alerts.setDiskThreshold($0) })) {
                        ForEach(SystemAlerts.diskThresholds, id: \.self) { Text("\($0) GB").tag($0) }
                    }
                    .labelsHidden().fixedSize().disabled(!alerts.diskAlert)
                }
                if notifier.denied {
                    HStack {
                        Text("Notifications are off for Elements.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Settings") { notifier.openSettings() }
                    }
                }
            } header: {
                Text("Notify me when")
            } footer: {
                Text("Low battery alerts for Bluetooth devices are on the Bluetooth page.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Updates") {
                Toggle("Check GitHub for new versions once a day", isOn: Binding(get: { updates.enabled }, set: { updates.setEnabled($0) }))
                HStack {
                    Text(updates.lastResult ?? "You have version \(updates.current).").foregroundStyle(.secondary)
                    Spacer()
                    if updates.available != nil { Button("Download") { updates.openDownload() } }
                    Button(updates.checking ? "Checking…" : "Check now") { updates.check(userInitiated: true) }
                        .disabled(updates.checking)
                }
            }
            Section("Permissions") {
                permissionRow("Accessibility", granted: ax.value,
                              detail: "Needed for key and mouse-button remaps.",
                              url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Input Monitoring")
                        Text("Needed to control the mouse lighting.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if lights.permissionNeeded {
                        Button("Open Settings") { lights.openInputMonitoringSettings() }
                        Button("Relaunch") { lights.relaunch() }
                    } else {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            }
            Section("About") {
                Text("Elements \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        ax.value = AXIsProcessTrusted()
        keys.refreshAccessibility()
    }

    private func permissionRow(_ name: String, granted: Bool, detail: String, url: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Open Settings") { NSWorkspace.shared.open(URL(string: url)!) }
            }
        }
    }
}
