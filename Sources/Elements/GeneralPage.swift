import SwiftUI

struct GeneralPage: View {
    @ObservedObject private var keys = KeyEngine.shared
    @ObservedObject private var login = LaunchAtLogin.shared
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
