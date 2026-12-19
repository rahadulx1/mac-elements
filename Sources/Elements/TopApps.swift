import AppKit
import Darwin

/// The apps using the most CPU and memory. Helper processes count toward the app they belong to (all of
/// Chrome's helpers show as "Google Chrome"). Sampled only while the panel shows the list.
@MainActor
final class TopApps: ObservableObject {
    static let shared = TopApps()

    struct Entry: Identifiable, Equatable {
        let id: String          // app bundle path, or process name
        let name: String
        let cpu: Double         // percent of one core
        let memory: UInt64      // bytes
        let pids: [pid_t]
        let appURL: URL?
    }

    @Published private(set) var byCPU: [Entry] = []
    @Published private(set) var byMemory: [Entry] = []
    private var watchers = 0
    private var timer: Timer?
    private var previous: [pid_t: UInt64] = [:]
    private var previousAt: UInt64 = 0
    private var busy = false
    nonisolated private static let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    func watch(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        if watchers > 0, timer == nil {
            refresh()
            let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if watchers == 0 {
            timer?.invalidate()
            timer = nil
            previous = [:]
        }
    }

    private func refresh() {
        guard !busy else { return }
        busy = true
        let prev = previous, prevAt = previousAt
        DispatchQueue.global(qos: .utility).async {
            let (entries, ticks, at) = Self.sample(previous: prev, previousAt: prevAt)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.busy = false
                    self.previous = ticks
                    self.previousAt = at
                    guard self.watchers > 0 else { return }
                    let cpu = Array(entries.sorted { $0.cpu > $1.cpu }.prefix(5))
                    let mem = Array(entries.sorted { $0.memory > $1.memory }.prefix(5))
                    if cpu != self.byCPU { self.byCPU = cpu }
                    if mem != self.byMemory { self.byMemory = mem }
                }
            }
        }
    }

    /// One pass over every process: CPU since `previous` (nil on the first pass) and memory footprint.
    nonisolated static func sample(previous: [pid_t: UInt64], previousAt: UInt64) -> ([Entry], [pid_t: UInt64], UInt64) {
        let now = mach_absolute_time()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return ([], [:], now) }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let elapsed = previousAt == 0 ? 0 : Double(now - previousAt) * timebase // ns
        var ticks: [pid_t: UInt64] = [:]
        struct Acc { var name: String; var cpu = 0.0; var mem: UInt64 = 0; var pids: [pid_t] = []; var url: URL? }
        var groups: [String: Acc] = [:]
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard ok == 0 else { continue }
            let t = info.ri_user_time + info.ri_system_time
            ticks[pid] = t
            var cpu = 0.0
            if elapsed > 0, let p = previous[pid], t >= p { cpu = Double(t - p) * timebase / elapsed * 100 }
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let path = len > 0 ? String(cString: pathBuf) : ""
            let key: String, name: String, url: URL?
            if let r = path.range(of: ".app/") {
                let appPath = String(path[..<r.lowerBound]) + ".app"
                key = appPath
                url = URL(fileURLWithPath: appPath)
                name = FileManager.default.displayName(atPath: appPath).replacingOccurrences(of: ".app", with: "")
            } else {
                var nameBuf = [CChar](repeating: 0, count: 256)
                proc_name(pid, &nameBuf, UInt32(nameBuf.count))
                name = String(cString: nameBuf).isEmpty ? (path as NSString).lastPathComponent : String(cString: nameBuf)
                key = "proc:" + name
                url = nil
            }
            guard !name.isEmpty else { continue }
            var acc = groups[key] ?? Acc(name: name, url: url)
            acc.cpu += cpu
            acc.mem += info.ri_phys_footprint
            acc.pids.append(pid)
            groups[key] = acc
        }
        let entries = groups.map { Entry(id: $0.key, name: $0.value.name, cpu: $0.value.cpu, memory: $0.value.mem,
                                         pids: $0.value.pids, appURL: $0.value.url) }
        return (entries, ticks, now)
    }

    /// The busiest app right now (for the high-CPU alert), from two quick passes half a second apart.
    nonisolated static func busiest() -> Entry? {
        let (_, t0, at0) = sample(previous: [:], previousAt: 0)
        Thread.sleep(forTimeInterval: 0.5)
        return sample(previous: t0, previousAt: at0).0.max { $0.cpu < $1.cpu }
    }

    /// Asks the app to quit (like ⌘Q); plain processes of this user get SIGTERM. Never touches other users'.
    func quit(_ e: Entry) {
        if let url = e.appURL {
            let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
            if !apps.isEmpty { apps.forEach { $0.terminate() }; return }
        }
        let me = getuid()
        for pid in e.pids {
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_uid == me else { continue }
            kill(pid, SIGTERM)
        }
    }

    /// Whether Quit applies: an app, or a process of this user.
    func canQuit(_ e: Entry) -> Bool {
        if e.appURL != nil { return !(e.appURL!.path.hasPrefix("/System/")) }
        guard let pid = e.pids.first else { return false }
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size && info.pbsi_uid == getuid()
    }
}
