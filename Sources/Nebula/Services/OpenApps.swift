import AppKit

/// What one process is using. `cpuTime` only ever grows; two readings give
/// the percentage.
struct ProcessUsage: Equatable {
    var memory: Int64 = 0
    var cpuTime: TimeInterval = 0
}

/// Turns the process list into "how much each open app uses".
///
/// Browsers and most big apps split their work among many helper processes,
/// so an app's own process alone would look much lighter than it is.
enum AppUsage {
    struct AppProcess: Equatable {
        let pid: pid_t
        let bundlePath: String
    }

    struct Sample {
        let date: Date
        /// By app, or by the first process of a loose group.
        let memory: [pid_t: Int64]
        /// By process, to compare with the next sample.
        let cpuTimes: [pid_t: TimeInterval]
        let owners: [pid_t: pid_t]
        /// Processes that belong to no app, by the first one of each group.
        var loose: [pid_t: [RunningProcess]] = [:]
    }

    /// The app each process works for: the closest app it was started by, or
    /// else the app whose bundle it (or who started it) lives in.
    static func owners(of processes: [RunningProcess], apps: [AppProcess]) -> [pid_t: pid_t] {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let appPIDs = Set(apps.map(\.pid))
        // Longest first: an app inside another app's bundle keeps its own.
        let bundles = apps.filter { !$0.bundlePath.isEmpty }.sorted { $0.bundlePath.count > $1.bundlePath.count }

        var result: [pid_t: pid_t] = [:]
        for process in processes {
            var chain: [RunningProcess] = []
            var current: RunningProcess? = process
            while let step = current, chain.count < 30, !chain.contains(where: { $0.pid == step.pid }) {
                chain.append(step)
                current = byPID[step.parent]
            }
            if let app = chain.first(where: { appPIDs.contains($0.pid) }) {
                result[process.pid] = app.pid
            } else if let app = chain.lazy.compactMap({ step in bundles.first { step.path.hasPrefix($0.bundlePath + "/") } }).first {
                result[process.pid] = app.pid
            }
        }
        return result
    }

    static func sample(processes: [RunningProcess], apps: [AppProcess], at date: Date = Date(),
                       usage: (pid_t) -> ProcessUsage? = ProcessTable.usage) -> Sample {
        let ofApps = owners(of: processes, apps: apps)
        let loose = LooseProcesses.groups(in: processes, owned: Set(ofApps.keys))
        let owners = ofApps.merging(loose.flatMap { root, members in members.map { ($0.pid, root) } }) { app, _ in app }
        var memory: [pid_t: Int64] = [:]
        var cpuTimes: [pid_t: TimeInterval] = [:]
        for (pid, app) in owners {
            guard let use = usage(pid) else { continue }
            memory[app, default: 0] += use.memory
            cpuTimes[pid] = use.cpuTime
        }
        return Sample(date: date, memory: memory, cpuTimes: cpuTimes, owners: owners, loose: loose)
    }

    /// Percentage by app, where 100 is one whole core. A process seen for the
    /// first time doesn't count yet: its total is from its whole life.
    static func cpu(from old: Sample, to new: Sample) -> [pid_t: Double] {
        let seconds = new.date.timeIntervalSince(old.date)
        guard seconds > 0 else { return [:] }
        var result: [pid_t: Double] = [:]
        for (pid, time) in new.cpuTimes {
            guard let app = new.owners[pid] else { continue }
            // Less than before: the number was reused by another process.
            let spent = old.cpuTimes[pid].map { max(0, time - $0) } ?? 0
            result[app, default: 0] += spent / seconds * 100
        }
        return result
    }
}

/// Heavy things that aren't apps: emulators, servers, compilers left behind.
enum LooseProcesses {
    /// Enough to matter on any Mac. Everything else stays out of the list.
    static let minimumMemory: Int64 = 300 * 1_048_576
    static let minimumCPU = 50.0
    /// A process that went over a limit stays listed this long, so a row
    /// doesn't come and go as the processor goes up and down.
    static let stay: TimeInterval = 30

    private static let system = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"]
    /// They run other commands, each with a life of its own: ending one
    /// command must not take the whole terminal session along.
    private static let hosts: Set = ["tmux", "screen", "zellij", "login", "sh", "bash", "zsh", "fish", "nu"]

    /// Groups each process with the ones it started, by the topmost one.
    static func groups(in processes: [RunningProcess], owned: Set<pid_t>, selfPID: pid_t = getpid()) -> [pid_t: [RunningProcess]] {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        func isLoose(_ process: RunningProcess) -> Bool {
            process.pid > 1 && !process.path.isEmpty && !owned.contains(process.pid)
                && !system.contains(where: process.path.hasPrefix) && !process.path.contains("/Nebula.app/")
        }
        var result: [pid_t: [RunningProcess]] = [:]
        for process in processes where isLoose(process) {
            var root = process, seen: Set = [process.pid], isOurs = process.pid == selfPID
            while !isOurs, let parent = byPID[root.parent], seen.insert(parent.pid).inserted {
                if parent.pid == selfPID { isOurs = true }
                guard isLoose(parent), !hosts.contains((parent.path as NSString).lastPathComponent) else { break }
                root = parent
            }
            if !isOurs { result[root.pid, default: []].append(process) }
        }
        return result
    }

    static func isHeavy(memory: Int64, cpu: Double?) -> Bool {
        memory >= minimumMemory || (cpu ?? 0) >= minimumCPU
    }

    /// A name people recognise, and where it runs. Goes through
    /// `WaitCandidates`, which never shows an argument that may be a secret.
    static func describe(_ process: RunningProcess, home: String = NSHomeDirectory()) -> (name: String, detail: String?) {
        if process.path.contains("/Android/sdk/emulator/") { return (L("Emulador Android"), nil) }
        if process.path.hasSuffix("/launchd_sim") { return (L("Simulador do iOS"), nil) }
        // Builds leave these running for hours, to start faster next time.
        for (piece, name) in [("GradleDaemon", "Gradle"), ("KotlinCompileDaemon", L("Compilador do Kotlin"))]
        where process.arguments.contains(where: { $0.hasSuffix(piece) }) {
            return (name, L("fica aberto para acelerar compilações"))
        }
        let (name, detail) = WaitCandidates.describe(process)
        // Part of an app that isn't open itself, like an updater.
        let app = process.path.range(of: ".app/").map { (String(process.path[..<$0.lowerBound]) as NSString).lastPathComponent }
        return (name, detail ?? app.map { L("parte do \($0)") } ?? WaitCandidates.shortFolder(process.folder, home: home).map { L("em \($0)") })
    }
}

extension ProcessTable {
    /// nil when the process is gone or belongs to someone else.
    static func usage(of pid: pid_t) -> ProcessUsage? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        return ProcessUsage(memory: Int64(info.ri_phys_footprint), cpuTime: ticks * secondsPerTick)
    }

    private static let secondsPerTick: Double = {
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(max(base.denom, 1)) / 1_000_000_000
    }()
}

/// The Mac's memory, counted as the Activity Monitor does.
struct MacMemory: Equatable {
    let used: Int64
    let total: Int64

    static func now() -> MacMemory? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pages = Int64(stats.internal_page_count) - Int64(stats.purgeable_count) + Int64(stats.wire_count) + Int64(stats.compressor_page_count)
        return MacMemory(used: max(0, pages) * Int64(getpagesize()), total: Int64(ProcessInfo.processInfo.physicalMemory))
    }
}

/// One row of "Apps abertos".
struct OpenApp: Identifiable, Equatable {
    enum Kind {
        case window, background
        /// Not an app: only shown when heavy.
        case process
    }

    let pid: pid_t
    let name: String
    let bundlePath: String
    let kind: Kind
    let openedAt: Date?
    let icon: NSImage?
    /// What a process is part of, or where it runs.
    var detail: String?
    var memory: Int64 = 0
    /// nil until there are two readings to compare.
    var cpu: Double?

    var id: pid_t { pid }

    /// Which running apps are listed. macOS's own background pieces (Dock,
    /// Control Center…) stay out: macOS reopens them, and closing them only
    /// makes the screen blink. So do the Finder, which never closes, and the
    /// Nebula itself.
    static func kind(policy: NSApplication.ActivationPolicy, bundleID: String?, bundlePath: String, isSelf: Bool) -> Kind? {
        if isSelf || bundleID == "com.apple.finder" || bundleID?.hasPrefix("local.nebula") == true { return nil }
        switch policy {
        case .regular: return .window
        case .accessory: return bundlePath.isEmpty || bundlePath.hasPrefix("/System/") || bundlePath.hasPrefix("/usr/") ? nil : .background
        default: return nil
        }
    }

    /// A helper living inside another listed app counts as part of it.
    static func isInside(_ path: String, anyOf bundles: [String]) -> Bool {
        bundles.contains { !$0.isEmpty && $0 != path && path.hasPrefix($0 + "/") }
    }
}

enum OpenAppSort: String, CaseIterable, Identifiable {
    case memory, cpu, name
    var id: String { rawValue }

    var title: String {
        switch self {
        case .memory: return L("Memória")
        case .cpu: return L("Processador")
        case .name: return L("Nome")
        }
    }

    func sorted(_ apps: [OpenApp]) -> [OpenApp] {
        apps.sorted { a, b in
            switch self {
            case .memory where a.memory != b.memory: return a.memory > b.memory
            case .cpu where (a.cpu ?? 0) != (b.cpu ?? 0): return (a.cpu ?? 0) > (b.cpu ?? 0)
            default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    /// New numbers in the old order, with newcomers at the end. Used while
    /// the pointer is over the list, so a row never moves under a click.
    static func keepingOrder(_ apps: [OpenApp], of old: [OpenApp]) -> [OpenApp] {
        let byPID = Dictionary(apps.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(old.map(\.pid))
        return old.compactMap { byPID[$0.pid] } + apps.filter { !known.contains($0.pid) }
    }
}

@MainActor
final class OpenAppsModel: ObservableObject {
    @Published private(set) var apps: [OpenApp]?
    @Published private(set) var memory: MacMemory?
    /// Asked to close and still open, with when it was asked.
    @Published private(set) var closing: [pid_t: Date] = [:]
    @Published private(set) var message: String?
    @Published var sort: OpenAppSort = .memory {
        didSet { if let apps { self.apps = sort.sorted(apps) } }
    }
    var keepsOrder = false

    /// Time given to an app to close by itself before saying it didn't.
    static let patience: TimeInterval = 5

    private var running: [pid_t: NSRunningApplication] = [:]
    private var last: AppUsage.Sample?
    private var groups: [pid_t: [RunningProcess]] = [:]
    private var heavyUntil: [pid_t: Date] = [:]
    /// The checks lower it to find their own small processes.
    var isHeavy = LooseProcesses.isHeavy
    private var isReading = false

    func refresh() async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }

        let found = NSWorkspace.shared.runningApplications.compactMap { app -> (app: NSRunningApplication, row: OpenApp)? in
            let path = app.bundleURL?.path ?? ""
            // `isTerminated` can take a moment to notice; the kernel doesn't.
            guard !app.isTerminated, let openedAt = ProcessTable.startDate(of: app.processIdentifier), let name = app.localizedName,
                  let kind = OpenApp.kind(policy: app.activationPolicy, bundleID: app.bundleIdentifier, bundlePath: path,
                                          isSelf: app.processIdentifier == getpid()) else { return nil }
            return (app, OpenApp(pid: app.processIdentifier, name: name, bundlePath: path, kind: kind,
                                 openedAt: openedAt, icon: app.icon))
        }
        let bundles = found.map(\.row.bundlePath)
        let listed = found.filter { $0.row.kind == .window || !OpenApp.isInside($0.row.bundlePath, anyOf: bundles) }

        let processes = listed.map { AppUsage.AppProcess(pid: $0.row.pid, bundlePath: $0.row.bundlePath) }
        let sample = await Task.detached { AppUsage.sample(processes: ProcessTable.withPaths(), apps: processes) }.value
        let cpu = last.map { AppUsage.cpu(from: $0, to: sample) }
        last = sample

        // Some may have closed while the numbers were being read.
        let open = listed.filter { !$0.app.isTerminated && ProcessTable.startDate(of: $0.row.pid) == $0.row.openedAt }
        running = Dictionary(open.map { ($0.row.pid, $0.app) }, uniquingKeysWith: { first, _ in first })
        groups = sample.loose
        let heavy = heavyRows(sample, cpu)
        closing = closing.filter { asked in running[asked.key] != nil || heavy.contains { $0.pid == asked.key } }
        let rows = heavy + open.map { item in
            var row = item.row
            row.memory = sample.memory[row.pid] ?? 0
            row.cpu = cpu.map { $0[row.pid] ?? 0 }
            return row
        }
        apps = keepsOrder ? OpenAppSort.keepingOrder(sort.sorted(rows), of: apps ?? []) : sort.sorted(rows)
        memory = MacMemory.now()
    }

    private func heavyRows(_ sample: AppUsage.Sample, _ cpu: [pid_t: Double]?) -> [OpenApp] {
        for root in sample.loose.keys where isHeavy(sample.memory[root] ?? 0, cpu?[root]) {
            heavyUntil[root] = sample.date.addingTimeInterval(LooseProcesses.stay)
        }
        heavyUntil = heavyUntil.filter { $0.value > sample.date && sample.loose[$0.key] != nil }
        return heavyUntil.keys.compactMap { root in
            // The group is named after its first process.
            guard let first = sample.loose[root]?.first(where: { $0.pid == root }),
                  ProcessTable.startDate(of: root) == first.startedAt else { return nil }
            let (name, detail) = LooseProcesses.describe(ProcessTable.withDetails(first))
            return OpenApp(pid: root, name: name, bundlePath: first.path, kind: .process, openedAt: first.startedAt, icon: nil,
                           detail: detail, memory: sample.memory[root] ?? 0, cpu: cpu.map { $0[root] ?? 0 })
        }
    }

    // MARK: - Closing

    /// Asks only the first process, which ends the ones it started; forcing
    /// has to reach each of them.
    private func signal(_ app: OpenApp, _ signal: Int32) {
        let members = (groups[app.pid] ?? []).filter { signal == SIGKILL || $0.pid == app.pid }
        message = nil
        var failed = false
        for process in members where ProcessTable.startDate(of: process.pid) == process.startedAt {
            closing[app.pid] = Date()
            if kill(process.pid, signal) != 0 && errno != ESRCH { failed = true }
        }
        if failed {
            closing[app.pid] = nil
            message = L("O macOS não deixou encerrar o \(app.name).")
        }
    }

    /// The same as ⌘Q: the app can ask to save, or refuse.
    /// A process that isn't an app has nothing to ask: it just ends.
    func close(_ app: OpenApp) {
        if app.kind == .process { return signal(app, SIGTERM) }
        guard let target = target(app) else { return }
        message = nil
        closing[app.pid] = Date()
        if !target.terminate() && !target.isTerminated {
            closing[app.pid] = nil
            message = L("O macOS não deixou fechar o \(app.name).")
        }
    }

    /// Ends it at once. Whatever wasn't saved is lost.
    func force(_ app: OpenApp) {
        if app.kind == .process { return signal(app, SIGKILL) }
        guard let target = target(app) else { return }
        message = nil
        closing[app.pid] = Date()
        if !target.forceTerminate() && !target.isTerminated {
            closing[app.pid] = nil
            message = L("O macOS não deixou forçar o \(app.name) a fechar.")
        }
    }

    /// Brings it to the front, where its question is.
    func show(_ app: OpenApp) {
        target(app)?.activate()
    }

    func refused(_ app: OpenApp, now: Date = Date()) -> Bool {
        closing[app.pid].map { now.timeIntervalSince($0) >= Self.patience } ?? false
    }

    /// The object from the listing, never one looked up by number: numbers
    /// are reused, and this could then be another app.
    private func target(_ app: OpenApp) -> NSRunningApplication? {
        guard let target = running[app.pid], !target.isTerminated, ProcessTable.startDate(of: app.pid) == app.openedAt else { return nil }
        return target
    }
}
