import Foundation

/// Lists what starts with the Mac: AppleScript-managed Login Items (via System
/// Events), plus user LaunchAgents and system LaunchAgents/LaunchDaemons found
/// as plist files on disk. Listing never requires a password. Agents are
/// turned on and off by `LaunchAgentControl`, for the current user only.
actor StartupItemsScanner {
    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private let control = LaunchAgentControl()

    private var disabledFolder: URL {
        FS.library("Application Support/Nebula/DisabledLaunchAgents")
    }

    func scan() async -> [StartupItem] {
        let agents = await scanAgents().items
        return ((try? await scanLoginItems()) ?? []) + agents
    }

    // MARK: - Agents and services

    /// `problem` is set when the on/off state couldn't be read.
    func scanAgents() async -> (items: [StartupItem], problem: String?) {
        let user = ShellRunner.run("/bin/launchctl", LaunchAgentControl.disabledArguments(domain: "gui/\(getuid())"))
        let system = ShellRunner.run("/bin/launchctl", LaunchAgentControl.disabledArguments(domain: "system"))
        let userStates = LaunchAgentControl.parseDisabled(user.output)
        let items = Self.plists(in: FS.library("LaunchAgents"), kind: .agent, states: userStates)
            + Self.plists(in: URL(fileURLWithPath: "/Library/LaunchAgents"), kind: .agent, states: userStates)
            + Self.plists(in: disabledFolder, kind: .agent, states: [:], movedAside: true)
            + Self.plists(in: URL(fileURLWithPath: "/Library/LaunchDaemons"), kind: .service, states: LaunchAgentControl.parseDisabled(system.output))
        let failed = user.exitCode != 0 || system.exitCode != 0
        return (items, failed ? L("Não deu para ler o que está ligado ou desligado. O estado mostrado pode estar errado.") : nil)
    }

    static func plists(in directory: URL, kind: StartupItemKind, states: [String: Bool], movedAside: Bool = false) -> [StartupItem] {
        FS.children(of: directory)
            .filter { $0.pathExtension == "plist" }
            .map { url in
                let plist = LaunchAgentControl.PlistInfo(at: url)
                return StartupItem(
                    name: plist.label ?? url.deletingPathExtension().lastPathComponent,
                    kind: kind,
                    plistURL: url,
                    label: plist.label,
                    path: plist.program,
                    enabled: !movedAside && LaunchAgentControl.isEnabled(plist, states: states),
                    movedAside: movedAside
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func setEnabled(_ enabled: Bool, _ item: StartupItem) throws {
        guard item.kind == .agent, let label = item.label, let plist = item.plistURL else { return }
        if item.movedAside {
            if enabled { try control.enableMovedAside(label: label, plist: plist, into: FS.library("LaunchAgents")) }
        } else if enabled {
            try control.enable(label: label, plist: plist)
        } else {
            try control.disable(label: label)
        }
    }

    // MARK: - Login items

    /// Items the user's account registered to open at login, via System Events.
    /// Reading this list may prompt for Automation permission the first time,
    /// and waits for the answer; `nonisolated` so that doesn't hold the agents.
    nonisolated func scanLoginItems() async throws -> [StartupItem] {
        let result = ShellRunner.run("/usr/bin/osascript", ["-e", Self.listScript])
        guard result.exitCode == 0 else { throw Problem(message: Self.automationMessage(result.output)) }
        return Self.parseLoginItems(result.output)
    }

    /// Takes an item off the login list; the app itself stays installed.
    nonisolated func removeLoginItem(_ item: StartupItem) async throws {
        let result = ShellRunner.run("/usr/bin/osascript", Self.removeArguments(name: item.name, path: item.path))
        guard result.exitCode == 0 else { throw Problem(message: Self.automationMessage(result.output)) }
    }

    // Control characters as separators: names may contain commas.
    static let listScript = """
        set fieldEnd to character id 31
        set itemEnd to character id 30
        set found to ""
        tell application "System Events"
            repeat with entry in (get login items)
                set entryPath to ""
                try
                    set entryPath to (path of entry) as text
                end try
                set found to found & (name of entry) & fieldEnd & entryPath & itemEnd
            end repeat
        end tell
        return found
        """

    static let removeScript = """
        on run argv
            set wantedName to item 1 of argv
            set wantedPath to item 2 of argv
            tell application "System Events"
                if wantedPath is "" then
                    delete (first login item whose name is wantedName)
                else
                    delete (first login item whose name is wantedName and path is wantedPath)
                end if
            end tell
        end run
        """

    /// Name and path go as arguments, never inside the script, so quotes in
    /// a name can't change what it does.
    static func removeArguments(name: String, path: String?) -> [String] {
        ["-e", removeScript, "--", name, path ?? ""]
    }

    static func parseLoginItems(_ output: String) -> [StartupItem] {
        var seen: Set<String> = []
        return output.split(separator: "\u{1E}").compactMap { entry in
            let fields = entry.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard let name = fields.first, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let path = fields.count > 1 && !fields[1].isEmpty && fields[1] != "missing value" ? fields[1] : nil
            let item = StartupItem(name: name, kind: .loginItem, plistURL: nil, path: path, enabled: true)
            return seen.insert(item.id).inserted ? item : nil
        }
    }

    static func automationMessage(_ output: String) -> String {
        // -1743: the user said no to "Nebula wants to control System Events".
        if output.contains("-1743") {
            return L("O Nebula não tem permissão para ver os itens de login. Nos Ajustes, vá em Privacidade e Segurança, Automação, e ligue System Events no Nebula.")
        }
        return L("Os itens de login não responderam. \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
}
