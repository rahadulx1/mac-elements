import Foundation

public protocol CommandRunner: Sendable {
    func run(_ executable: String, _ args: [String]) -> (status: Int32, stdout: String)
}

/// Runs a process, capturing stdout. Terminates it after `timeout` seconds (status -1).
public struct ProcessRunner: CommandRunner {
    public var timeout: TimeInterval
    public var extraPath: [String]

    public init(timeout: TimeInterval = 120, extraPath: [String] = CleanerEnvironment.live().toolSearchPaths) {
        self.timeout = timeout
        self.extraPath = extraPath
    }

    public func run(_ executable: String, _ args: [String]) -> (status: Int32, stdout: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        let existing = env["PATH"].map { [$0] } ?? []
        env["PATH"] = (extraPath + existing).joined(separator: ":")
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return (-1, "") }

        // Drain the pipe concurrently so a chatty child can't block on a full buffer.
        let box = DataBox()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }
        var timedOut = false
        if done.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            p.terminate()
            if done.wait(timeout: .now() + 2) == .timedOut { kill(p.processIdentifier, SIGKILL); done.wait() }
        }
        _ = readDone.wait(timeout: .now() + 5)
        let text = String(decoding: box.data, as: UTF8.self)
        return (timedOut ? -1 : p.terminationStatus, text)
    }
}

private final class DataBox: @unchecked Sendable { var data = Data() }
