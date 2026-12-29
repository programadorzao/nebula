import Foundation

/// One process of this user, as the kernel describes it. `arguments` never
/// includes the environment: `ScheduledWakeFinder.parseArguments` stops
/// before it.
struct RunningProcess: Equatable {
    let pid: pid_t
    let parent: pid_t
    let startedAt: Date
    var path = ""
    var arguments: [String] = []
    /// The folder it is working in.
    var folder: String?
}

/// Read-only look at this user's processes.
enum ProcessTable {
    static func isRunning(_ process: WatchedProcess) -> Bool {
        startDate(of: process.pid) == process.startedAt
    }

    /// nil when nothing runs under this number.
    static func startDate(of pid: pid_t) -> Date? {
        read([CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]).first { $0.pid == pid }?.startedAt
    }

    /// Every process of this user, with arguments and folder.
    static func all() -> [RunningProcess] {
        read([CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]).map { process in
            var process = process
            process.path = path(of: process.pid)
            process.arguments = arguments(of: process.pid)
            process.folder = folder(of: process.pid)
            return process
        }
    }

    /// Same processes, with only the path of each: much lighter, for lists
    /// that refresh by themselves.
    static func withPaths() -> [RunningProcess] {
        read([CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]).map { process in
            var process = process
            process.path = path(of: process.pid)
            return process
        }
    }

    static func withDetails(_ process: RunningProcess) -> RunningProcess {
        var process = process
        process.arguments = arguments(of: process.pid)
        process.folder = folder(of: process.pid)
        return process
    }

    private static func read(_ name: [Int32]) -> [RunningProcess] {
        var mib = name
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0 else { return [] }
        // A few extra slots for processes born between the two calls.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 16)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &list, &size, nil, 0) == 0 else { return [] }
        return list.prefix(size / MemoryLayout<kinfo_proc>.stride).compactMap { info in
            // A zombie has already finished; only its parent hasn't noticed.
            guard Int32(info.kp_proc.p_stat) != SZOMB else { return nil }
            let start = info.kp_proc.p_un.__p_starttime
            return RunningProcess(
                pid: info.kp_proc.p_pid, parent: info.kp_eproc.e_ppid,
                startedAt: Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
            )
        }
    }

    private static func path(of pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : ""
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        return ScheduledWakeFinder.parseArguments(Array(buffer.prefix(size))) ?? []
    }

    private static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }
}

/// Tells when one exact process ends, without polling.
@MainActor
final class ProcessWatcher {
    private var source: DispatchSourceProcess?

    /// `onExit` runs once, also when the process was already gone.
    func watch(_ process: WatchedProcess, onExit: @escaping @MainActor () -> Void) {
        stop()
        let source = DispatchSource.makeProcessSource(identifier: process.pid, eventMask: .exit, queue: .main)
        let finish: @MainActor () -> Void = { [weak self, weak source] in
            guard let self, let source, self.source === source else { return }
            self.stop()
            onExit()
        }
        source.setEventHandler { MainActor.assumeIsolated { finish() } }
        // Only from here on is the number tied to this source. If it already
        // belongs to another process, the one asked for has ended.
        source.setRegistrationHandler {
            MainActor.assumeIsolated { if !ProcessTable.isRunning(process) { finish() } }
        }
        self.source = source
        source.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
    }
}
