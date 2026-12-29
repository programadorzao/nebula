import Foundation

/// The `caffeinate` the wake daemon started for this user: what holds the
/// Mac awake for a while after a scheduled wake.
struct ScheduledWake: Equatable {
    let pid: pid_t
    let startedAt: Date
    let endsAt: Date
}

/// Finds a process of this user by its exact arguments. Nothing broader: the
/// "Encerrar" button sends a signal to whatever this returns.
enum ScheduledWakeFinder {
    static func find() -> ScheduledWake? {
        processes(running: PowerScripts.stayAwakeCommand()).map {
            ScheduledWake(pid: $0.pid, startedAt: $0.startedAt,
                          endsAt: $0.startedAt.addingTimeInterval(TimeInterval(PowerScripts.stayAwakeSeconds)))
        }.max { $0.endsAt < $1.endsAt }
    }

    /// Looks again right before the signal: the process may have ended and
    /// its number may belong to something else by now.
    @discardableResult
    static func end(_ wake: ScheduledWake) -> Bool {
        terminate(pid: wake.pid, startedAt: wake.startedAt, running: PowerScripts.stayAwakeCommand())
    }

    static func terminate(pid: pid_t, startedAt: Date, running command: [String]) -> Bool {
        guard processes(running: command).contains(where: { $0.pid == pid && $0.startedAt == startedAt }) else { return false }
        return kill(pid, SIGTERM) == 0
    }

    static func processes(running command: [String]) -> [(pid: pid_t, startedAt: Date)] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [] }
        // A few extra slots for processes born between the two calls.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 16)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &list, &size, nil, 0) == 0 else { return [] }

        return list.prefix(size / MemoryLayout<kinfo_proc>.stride).compactMap { info in
            let pid = info.kp_proc.p_pid
            guard arguments(of: pid) == command else { return nil }
            let start = info.kp_proc.p_un.__p_starttime
            return (pid, Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000))
        }
    }

    private static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseArguments(Array(buffer.prefix(size)))
    }

    /// KERN_PROCARGS2 layout: argc, the executable's path, NUL padding, then
    /// the arguments, each ending in NUL (the environment comes after).
    static func parseArguments(_ buffer: [UInt8]) -> [String]? {
        guard buffer.count > 4 else { return nil }
        let argc = buffer.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return nil }
        var i = 4
        while i < buffer.count, buffer[i] != 0 { i += 1 }
        while i < buffer.count, buffer[i] == 0 { i += 1 }
        var result: [String] = []
        while result.count < Int(argc), i < buffer.count {
            let end = buffer[i...].firstIndex(of: 0) ?? buffer.count
            result.append(String(decoding: buffer[i..<end], as: UTF8.self))
            i = end + 1
        }
        return result.count == Int(argc) ? result : nil
    }
}
