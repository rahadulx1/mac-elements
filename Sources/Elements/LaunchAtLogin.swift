import ServiceManagement

@MainActor
final class LaunchAtLogin: ObservableObject {
    static let shared = LaunchAtLogin()

    @Published var lastError: String?
    @Published var isEnabled = SMAppService.mainApp.status == .enabled {
        didSet {
            guard isEnabled != oldValue else { return }
            do {
                if isEnabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                lastError = nil
            } catch {
                lastError = "Launch at login: \(error.localizedDescription) (try moving Elements to Applications first)"
                isEnabled = SMAppService.mainApp.status == .enabled
            }
        }
    }
}
