import Foundation

public enum CategoryID: String, CaseIterable, Sendable {
    case userCaches, logs, developer, browsers, mail, systemCaches, installers, snapshots, trash, leftovers

    public var title: String {
        switch self {
        case .userCaches: return "User caches"
        case .logs: return "Logs & crash reports"
        case .developer: return "Developer junk"
        case .browsers: return "Browser caches"
        case .mail: return "Mail & Messages caches"
        case .systemCaches: return "System caches & logs"
        case .installers: return "macOS installers & updates"
        case .snapshots: return "Time Machine local snapshots"
        case .trash: return "Trash"
        case .leftovers: return "Leftovers from removed apps"
        }
    }

    /// Containers-based items check Full Disk Access per item instead.
    public var needsFullDiskAccess: Bool { self == .mail }
}

public enum Owner: Hashable, Sendable { case bundleID(String), process(String) }

public enum CleanAction: Hashable, Sendable {
    case deleteContents                          // delete each URL in `paths` (child entries, never the root)
    case trash                                   // FileManager.trashItem each path (leftovers only)
    case command(tool: String, args: [String])   // run as user (brew/docker/simctl/pnpm/go)
    case deleteSnapshot(date: String)            // admin, via clean-admin.sh
}

public struct CleanItem: Identifiable, Hashable, Sendable {
    public var id: String
    public var category: CategoryID
    public var title: String
    public var paths: [URL]
    public var action: CleanAction
    public var size: UInt64?
    public var owner: Owner?
    public var needsAdmin: Bool
    public var defaultSelected: Bool
    public var disabledReason: String?
    /// Its app is open: cleaned automatically once that app quits (set by the scanner).
    public var waitsForQuit: Bool = false

    /// Safe to delete while its app runs: finished crash reports and logs (nothing the app reads back).
    public var safeWhileOpen: Bool {
        category == .logs || paths.contains { $0.path.contains("/Crashpad/completed") }
    }

    /// Stable id: "<category.rawValue>:<key>", key = first path's `path`, or
    /// "tool arg1 arg2" for commands, or the snapshot date.
    public static func makeID(category: CategoryID, paths: [URL], action: CleanAction) -> String {
        let key: String
        switch action {
        case .command(let tool, let args): key = ([tool] + args).joined(separator: " ")
        case .deleteSnapshot(let date): key = date
        case .deleteContents, .trash: key = paths.first?.path ?? ""
        }
        return "\(category.rawValue):\(key)"
    }

    /// `id` is computed with `makeID` unless given explicitly.
    public init(id: String? = nil, category: CategoryID, title: String, paths: [URL] = [],
                action: CleanAction, size: UInt64? = nil, owner: Owner? = nil,
                needsAdmin: Bool = false, defaultSelected: Bool = true, disabledReason: String? = nil) {
        self.id = id ?? CleanItem.makeID(category: category, paths: paths, action: action)
        self.category = category
        self.title = title
        self.paths = paths
        self.action = action
        self.size = size
        self.owner = owner
        self.needsAdmin = needsAdmin
        self.defaultSelected = defaultSelected
        self.disabledReason = disabledReason
    }
}
