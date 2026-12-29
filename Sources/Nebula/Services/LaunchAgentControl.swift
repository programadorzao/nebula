import Foundation

/// Turns the user's LaunchAgents on and off with `launchctl`, leaving the
/// plist where it is. Commands go through `launchctl`, so the checks can run
/// the whole flow without touching a real agent.
struct LaunchAgentControl {
    enum Failure: LocalizedError, Equatable {
        case refused(String)
        case stillRunning
        case notStarted(String)
        case alreadyExists(String)

        var errorDescription: String? {
            switch self {
            case .refused(let why): return L("O macOS recusou a mudança. \(why)")
            case .stillRunning: return L("Ele não vai mais iniciar com o Mac, mas continua aberto agora. Para ao sair da sessão.")
            case .notStarted(let why): return L("Ele vai iniciar no próximo login, mas não deu para abrir agora. \(why)")
            case .alreadyExists(let name): return L("Já existe um \(name) em LaunchAgents. O app deve ter criado outro. Nada foi mudado.")
            }
        }
    }

    struct PlistInfo {
        let label: String?
        let program: String?
        let disabled: Bool

        init(at url: URL) {
            let plist = NSDictionary(contentsOf: url)
            let raw = plist?["Label"] as? String
            // A "/" would change which service the launchctl target means.
            label = raw.flatMap { $0.isEmpty || $0.contains("/") ? nil : $0 }
            program = plist?["Program"] as? String ?? (plist?["ProgramArguments"] as? [String])?.first
            disabled = plist?["Disabled"] as? Bool ?? false
        }
    }

    var uid = getuid()
    var launchctl: ([String]) -> ShellRunner.Result = { ShellRunner.run("/bin/launchctl", $0) }
    /// Between checks that a stopped agent is really gone.
    var pause: () -> Void = { usleep(300_000) }

    private var domain: String { "gui/\(uid)" }

    // MARK: - State

    static func disabledArguments(domain: String) -> [String] { ["print-disabled", domain] }

    /// Label → is it disabled. Only services somebody turned on or off are
    /// listed; for the others the plist's own "Disabled" key counts.
    static func parseDisabled(_ output: String) -> [String: Bool] {
        var states: [String: Bool] = [:]
        for line in output.split(separator: "\n") {
            guard let arrow = line.range(of: "\" => ", options: .backwards),
                  let quote = line.firstIndex(of: "\""), quote < arrow.lowerBound else { continue }
            let label = String(line[line.index(after: quote)..<arrow.lowerBound])
            switch line[arrow.upperBound...].trimmingCharacters(in: .whitespaces) {
            case "disabled", "true": states[label] = true
            case "enabled", "false": states[label] = false
            default: continue
            }
        }
        return states
    }

    static func isEnabled(_ plist: PlistInfo, states: [String: Bool]) -> Bool {
        guard let label = plist.label else { return false }
        return !(states[label] ?? plist.disabled)
    }

    // MARK: - Commands

    func disable(label: String) throws {
        try require(["disable", "\(domain)/\(label)"])
        if !unload(label) { throw Failure.stillRunning }
    }

    func enable(label: String, plist: URL) throws {
        // `enable` first: launchd won't load a service that is disabled.
        try require(["enable", "\(domain)/\(label)"])
        guard !isLoaded(label) else { return }
        let result = launchctl(["bootstrap", domain, plist.path])
        if result.exitCode != 0, !isLoaded(label) { throw Failure.notStarted(Self.clean(result.output)) }
    }

    /// Older versions of Nebula turned agents off by moving the plist away.
    func enableMovedAside(label: String, plist: URL, into folder: URL) throws {
        let destination = folder.appendingPathComponent(plist.lastPathComponent)
        guard !FS.exists(destination) else { throw Failure.alreadyExists(plist.lastPathComponent) }
        try FS.fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try FS.fm.moveItem(at: plist, to: destination)
        try enable(label: label, plist: destination)
    }

    /// Stops a loaded agent. False when it is still there afterwards.
    @discardableResult
    func unload(_ label: String) -> Bool {
        guard isLoaded(label) else { return true }
        // The exit code isn't reliable (36 is "in progress"), so look again.
        _ = launchctl(["bootout", "\(domain)/\(label)"])
        for _ in 0..<10 {
            if !isLoaded(label) { return true }
            pause()
        }
        return false
    }

    private func isLoaded(_ label: String) -> Bool {
        launchctl(["print", "\(domain)/\(label)"]).exitCode == 0
    }

    private func require(_ arguments: [String]) throws {
        let result = launchctl(arguments)
        guard result.exitCode == 0 else { throw Failure.refused(Self.clean(result.output)) }
    }

    private static func clean(_ output: String) -> String {
        output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
