import Foundation

/// Throwaway `UserDefaults` suites for tests, removed (with their plist files) by `removeAll()`
/// at the end of the run, so tests leave nothing in `~/Library/Preferences`.
enum TestDefaults {
    nonisolated(unsafe) private static var names: [String] = []

    static func fresh() -> UserDefaults {
        let name = "g102.tests.\(UUID().uuidString)"
        names.append(name)
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    static func removeAll() {
        let prefs = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Preferences")
        for name in names {
            UserDefaults.standard.removePersistentDomain(forName: name)
            CFPreferencesSynchronize(name as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            try? FileManager.default.removeItem(at: prefs.appending(path: name + ".plist"))
        }
        names.removeAll()
    }
}
