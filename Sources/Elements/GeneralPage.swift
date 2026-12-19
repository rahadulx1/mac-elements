import SwiftUI

struct GeneralPage: View {
    @ObservedObject private var keys = KeyEngine.shared
    @ObservedObject private var login = LaunchAtLogin.shared
    @ObservedObject private var lights = LightingController.shared
    @StateObject private var ax = Local(AXIsProcessTrusted())

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: $login.isEnabled)
                if let e = login.lastError { Text(e).font(.caption).foregroundStyle(.red) }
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
            Section("Cleaner") {
                CleanerAccessRow(c: CleanerController.shared)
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

private struct CleanerAccessRow: View {
    @ObservedObject var c: CleanerController

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Passwordless cleaning")
                Text(c.passwordlessReady
                     ? "Set up. Cleaning system caches and logs needs no password; Time Machine snapshots still ask."
                     : "Set up the first time a clean needs your password.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if c.passwordlessReady {
                Button("Remove") { c.removePasswordless() }
            } else {
                Label("Not set up", systemImage: "lock").foregroundStyle(.secondary)
            }
        }
        .onAppear { c.refreshPasswordless() }
    }
}
