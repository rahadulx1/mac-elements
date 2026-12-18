import Foundation

/// Bundle ids and process names that are running right now.
public struct RunningSet: Sendable {
    public var bundleIDs: Set<String>
    public var processNames: Set<String>

    public init(bundleIDs: Set<String> = [], processNames: Set<String> = []) {
        self.bundleIDs = bundleIDs
        self.processNames = processNames
    }

    /// Bundle ids compare case-insensitively; process names exactly. No owner is never running.
    public func isRunning(_ owner: Owner?) -> Bool {
        switch owner {
        case .bundleID(let id)?:
            let lower = id.lowercased()
            return bundleIDs.contains { $0.lowercased() == lower }
        case .process(let name)?:
            return processNames.contains(name)
        case nil:
            return false
        }
    }
}
