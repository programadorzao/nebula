import Foundation

/// Runs each Tune-up task as a plain macOS command. Tasks marked `needsAdmin`
/// go through the standard `osascript ... with administrator privileges`
/// prompt, which is macOS's own native dialog — this app never sees the password.
enum TuneUpRunner {

    static func run(_ task: TuneUpTaskID) -> TuneUpTaskStatus {
        switch task {
        case .freeMemory:
            return status(for: task, ShellRunner.runAsAdmin("/usr/sbin/purge"))
        case .flushDNS:
            return status(for: task, ShellRunner.runAsAdmin("/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder"))
        case .reindexSpotlight:
            return status(for: task, ShellRunner.runAsAdmin("/usr/bin/mdutil -E /"))
        case .resetQuickLook:
            return status(for: task, ShellRunner.run("/usr/bin/qlmanage", ["-r", "cache"]))
        case .rebuildLaunchServices:
            return rebuildLaunchServices()
        case .rebuildFonts:
            return status(for: task, ShellRunner.run("/usr/bin/atsutil", ["databases", "-remove"]))
        case .deleteSnapshots:
            return deleteSnapshots()
        case .verifyDisk:
            return status(for: task, ShellRunner.run("/usr/sbin/diskutil", ["verifyVolume", "/"]))
        }
    }

    // MARK: - Reading results

    static func status(for task: TuneUpTaskID, _ result: ShellRunner.Result) -> TuneUpTaskStatus {
        if result.exitCode == 0 { return .success(doneMessage(for: task)) }
        if isUserCancellation(result) { return .cancelled }
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(output.isEmpty ? L("O comando terminou com erro \(result.exitCode).") : output)
    }

    /// osascript translates the sentence but always ends it with the code.
    static func isUserCancellation(_ result: ShellRunner.Result) -> Bool {
        result.exitCode != 0 && result.output.contains("(-128)")
    }

    // MARK: - "Abrir com"

    /// `-kill`, which every recipe on the web uses, was removed by Apple ("it
    /// was dangerous"). What `lsregister -h` still offers: collect what
    /// points to apps that are gone, then register the installed ones again.
    static let launchServicesSteps: [[String]] = [["-gc"], ["-r", "-f", "-apps", "system,local,user"]]

    private static func rebuildLaunchServices() -> TuneUpTaskStatus {
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        for arguments in launchServicesSteps {
            let result = ShellRunner.run(lsregister, arguments)
            if result.exitCode != 0 { return status(for: .rebuildLaunchServices, result) }
        }
        return .success(doneMessage(for: .rebuildLaunchServices))
    }

    // MARK: - Snapshots

    /// Dates of the Time Machine snapshots in `tmutil listlocalsnapshots`
    /// output. Anything else there (a header, a macOS update snapshot) is left
    /// out, so nothing but a date ever reaches the admin command.
    static func snapshotDates(in output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let match = String(line).trimmingCharacters(in: .whitespaces)
                .wholeMatch(of: #/com\.apple\.TimeMachine\.(\d{4}-\d{2}-\d{2}-\d{6})(\.local)?/#) else { return nil }
            return String(match.1)
        }
    }

    static func snapshotStatus(before: Int, after: Int) -> TuneUpTaskStatus {
        let left = after == 1 ? L("resta 1") : L("restam \(after)")
        if after >= before { return .failure(L("Nenhum snapshot foi apagado: \(left).")) }
        let gone = before - after
        return .success((gone == 1 ? L("1 snapshot apagado") : L("\(gone) snapshots apagados")) + (after == 0 ? L(". Não resta nenhum.") : "; \(left)."))
    }

    private static func deleteSnapshots() -> TuneUpTaskStatus {
        func list() -> ShellRunner.Result { ShellRunner.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]) }

        let listing = list()
        guard listing.exitCode == 0 else { return status(for: .deleteSnapshots, listing) }
        let dates = snapshotDates(in: listing.output)
        guard !dates.isEmpty else { return .success(L("Não havia nenhum snapshot local do Time Machine.")) }

        let commands = dates.map { "/usr/bin/tmutil deletelocalsnapshots \($0)" }.joined(separator: "; ")
        let result = ShellRunner.runAsAdmin(commands)
        if isUserCancellation(result) { return .cancelled }

        // The count says what happened better than the exit code, which only
        // covers the last snapshot.
        let check = list()
        guard check.exitCode == 0 else { return status(for: .deleteSnapshots, check) }
        return snapshotStatus(before: dates.count, after: snapshotDates(in: check.output).count)
    }

    private static func doneMessage(for task: TuneUpTaskID) -> String {
        switch task {
        case .freeMemory: return L("Cache de disco esvaziado.")
        case .flushDNS: return L("Cache de DNS limpo.")
        case .reindexSpotlight: return L("Índice apagado. A busca fica incompleta até o macOS terminar de indexar.")
        case .resetQuickLook: return L("Miniaturas apagadas. Elas são refeitas conforme você abre as pastas.")
        case .rebuildLaunchServices: return L("Registro limpo e apps registrados de novo. Se o menu não mudar, reabra o Finder.")
        case .rebuildFonts: return L("Banco de fontes apagado. Saia da conta ou reinicie para o macOS refazer.")
        case .deleteSnapshots: return L("Snapshots locais apagados.")
        case .verifyDisk: return L("O disco de inicialização está OK.")
        }
    }
}
