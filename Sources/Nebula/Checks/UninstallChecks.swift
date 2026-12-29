import Foundation

/// Checks for: desinstalador e itens de login. Run with `Nebula --check uninstall`.
enum UninstallChecks {
    static func run(_ t: CheckRun) async {
        matching(t)
        ownership(t)
        protections(t)
        await uninstallOrder(t)
        await bundlesOnDisk(t)
        launchctlParsing(t)
        await launchctlCommands(t)
        loginItems(t)
    }

    private typealias M = UninstallMatcher

    // MARK: - What belongs to an app

    private static func matching(_ t: CheckRun) {
        func check(_ target: M.Target, _ file: String, _ expected: M.Match, in folder: M.Folder = .regular) {
            t.equal(M.match(file, in: folder, target: target, others: .init()), expected, "\(target.bundleID): \(file)")
        }

        let code = M.Target(names: ["Code", "Visual Studio Code"], bundleID: "com.microsoft.VSCode")
        for other in ["Xcode", "Codex", "opencode", "@opencode-ai", "ai.opencode.desktop", "google-vscode-extension", "cloud-code",
                      "com.apple.dt.Xcode", "com.apple.dt.Xcode.plist", "com.apple.onetimepasscodes.plist", "com.vscodium", "VSCodium",
                      "com.microsoft.VSCodeInsiders", "com.microsoft.VSCodeInsiders.plist", "com.microsoft.shared.plist",
                      "backup-com.microsoft.VSCode", "Code Cache"] {
            check(code, other, .none)
        }
        for own in ["com.microsoft.VSCode", "com.microsoft.VSCode.plist", "com.microsoft.VSCode.ShipIt", "com.microsoft.VSCode.savedState",
                    "com.microsoft.VSCode.binarycookies", "com.microsoft.VSCode.helper.plist", "COM.MICROSOFT.vscode.plist",
                    "com.microsoft.VSCode.7F3A1C00-0000-0000-0000-000000000000.plist"] {
            check(code, own, .certain)
        }
        for doubtful in ["Code", "code", "Visual Studio Code", "Code.plist"] { check(code, doubtful, .maybe) }

        let claude = M.Target(names: ["Claude"], bundleID: "com.anthropic.claudefordesktop")
        for other in ["claude-cli-nodejs", "claude-hostloop-plugins", "Claude Duet", "com.anthropic.claude-code-url-handler", "com.anthropic.aibo.macOS"] {
            check(claude, other, .none)
        }
        check(claude, "com.anthropic.claudefordesktop.ShipIt", .certain)
        check(claude, "Claude", .maybe)

        let xcode = M.Target(names: ["Xcode"], bundleID: "com.apple.dt.Xcode")
        check(xcode, "com.apple.dt.xcodebuild", .none)
        check(xcode, "com.apple.dt.Xcode.ITunesSoftwareService", .certain)

        let app = M.Target(names: ["App"], bundleID: "com.x.App")
        for file in ["com.x.AppPro", "com.x.AppPro.plist", "com.x.App2", "com.x", "xcom.x.App"] { check(app, file, .none) }
        for file in ["com.x.App.plist", "com.x.App.savedState", "com.x.App.binarycookies", "com.x.App.ShipIt", "com.x.App-dados"] { check(app, file, .certain) }

        // Group prefixes count only where macOS uses them.
        for file in ["group.com.x.App", "group.com.x.App.shared", "UBF8T346G9.com.x.App", "UBF8T346G9.group.com.x.App", "group.UBF8T346G9.com.x.App", "com.x.App"] {
            check(app, file, .certain, in: .grouped)
        }
        for file in ["group.com.x.AppPro", "UBF8T346G9.com.x.AppPro", "UBF8T346G9.Office", "abc.com.x.App", "ubf8t346g9x.com.x.App"] {
            check(app, file, .none, in: .grouped)
        }
        check(app, "group.com.x.App", .none)

        // Helpers inside the app, except the ones many apps ship.
        let docker = M.Target(names: ["Docker"], bundleID: "com.docker.docker",
                              embeddedIDs: ["com.docker.helper", "com.electron.dockerdesktop", "org.sparkle-project.Downloader", "com.google.GoogleUpdater", "com.apple.dt.Tool"])
        check(docker, "com.electron.dockerdesktop.plist", .certain)
        check(docker, "com.docker.helper.plist", .certain)
        check(docker, "com.docker.outro.plist", .none)
        check(docker, "org.sparkle-project.Downloader", .maybe)
        check(docker, "com.google.GoogleUpdater", .maybe)
        check(docker, "com.apple.dt.Tool.plist", .none)

        // Loose identifiers are never enough to mark what comes after them.
        let vendor = M.Target(names: ["Vendor"], bundleID: "com.vendor")
        check(vendor, "com.vendor.plist", .certain)
        check(vendor, "com.vendor.outroapp.plist", .maybe)
        let single = M.Target(names: ["Player"], bundleID: "player")
        check(single, "player.plist", .maybe)
        check(single, "player.outro", .none)
        check(M.Target(names: ["Google"], bundleID: "com.google.app"), "Google", .none)
    }

    private static func ownership(_ t: CheckRun) {
        let chrome = M.Target(names: ["Google Chrome"], bundleID: "com.google.Chrome")
        let others = M.Others(ids: ["com.google.Chrome.canary", "com.google.Chrome.app.pomma"], names: ["Notas"])
        func match(_ file: String, _ target: M.Target, _ others: M.Others, _ folder: M.Folder = .regular) -> M.Match {
            M.match(file, in: folder, target: target, others: others)
        }
        t.equal(match("com.google.Chrome.canary.plist", chrome, others), .none, "arquivo do Canary instalado não é do Chrome")
        t.equal(match("com.google.Chrome.CANARY", chrome, others), .none, "dono conferido sem diferenciar maiúsculas")
        t.equal(match("com.google.Chrome.app.pomma.plist", chrome, others), .none, "app web do Chrome é outro app")
        t.equal(match("com.google.Chrome.plist", chrome, others), .certain, "o do próprio Chrome continua certo")
        t.equal(match("group.com.google.Chrome.canary", chrome, others, .grouped), .none, "grupo do Canary também não")
        t.equal(match("com.x.App.plist", .init(names: [], bundleID: "com.x.App"), .init(ids: ["com.x"])), .certain, "identificador mais curto de outro app não toma o arquivo")
        t.equal(match("com.x.App.plist", .init(names: [], bundleID: "com.x.App"), .init(ids: ["com.x.App"])), .none, "duas cópias do mesmo app: a outra ainda usa")
        t.equal(match("com.y.Helper.plist", .init(names: [], bundleID: "com.x.App", embeddedIDs: ["com.y.Helper"]), .init(ids: ["com.y.Helper"])), .none, "ajudante que outro app também traz")
        t.equal(match("Notas", .init(names: ["Notas"], bundleID: "com.x.Notas"), others), .none, "nome igual ao de outro app instalado")

        t.equal(M.longerIdentifiers(in: "com.x.App.beta.helper.plist", folder: .regular, target: .init(names: [], bundleID: "com.x.App")),
                ["com.x.app.beta", "com.x.app.beta.helper"], "identificadores a conferir com o macOS")
        t.equal(M.longerIdentifiers(in: "com.x.App.plist", folder: .regular, target: .init(names: [], bundleID: "com.x.App")), [], "nada a conferir no arquivo do próprio app")
    }

    private static func protections(_ t: CheckRun) {
        let url = URL(fileURLWithPath: "/Applications/X.app")
        t.equal(AppsScanner.protection(identifier: "com.apple.dt.Xcode", url: url, aliasTarget: nil), .apple, "app da Apple protegido")
        t.equal(AppsScanner.protection(identifier: "local.nebula", url: url, aliasTarget: nil), .nebula, "Nebula protegido")
        t.equal(AppsScanner.protection(identifier: nil, url: url, aliasTarget: nil), .unknownIdentifier, "sem identificador protegido")
        t.equal(AppsScanner.protection(identifier: "com.x.App", url: url, aliasTarget: URL(fileURLWithPath: "/a/X.app")), .alias(URL(fileURLWithPath: "/a/X.app")), "atalho não é o app")
        t.equal(AppsScanner.protection(identifier: "com.applesauce.App", url: url, aliasTarget: nil), nil, "app comum pode ser removido")
    }

    // MARK: - Order of the removal

    private static func uninstallOrder(_ t: CheckRun) async {
        struct Refused: LocalizedError { var errorDescription: String? { "Sem permissão." } }
        let app = URL(fileURLWithPath: "/teste/X.app")
        let files = [URL(fileURLWithPath: "/teste/a"), URL(fileURLWithPath: "/teste/b")]

        func run(app: URL?, refusing refused: Set<URL> = [], cancelAfter: Int? = nil) async -> (Uninstaller.Outcome, [URL], [Int]) {
            var touched: [URL] = [], steps: [Int] = []
            let outcome = await Uninstaller.run(app: app, leftovers: files, trash: { urls, onProgress in
                var result = BulkRemovalResult()
                for (i, url) in urls.enumerated() {
                    if let cancelAfter, touched.count >= cancelAfter { result.cancelled = true; break }
                    await onProgress(i + 1, urls.count, url)
                    touched.append(url)
                    if refused.contains(url) { result.failures.append(.init(url: url, error: Refused())) } else { result.succeeded.append(url) }
                }
                return result
            }, onProgress: { step, _, _ in steps.append(step) })
            return (outcome, touched, steps)
        }

        let (ok, okTouched, steps) = await run(app: app)
        t.equal(okTouched, [app] + files, "o app vai primeiro")
        t.equal(steps, [1, 2, 3], "progresso segue de uma parte para a outra")
        t.equal(Uninstaller.message(for: ok, appName: "X", asked: 2), nil, "sem aviso quando tudo deu certo")

        let (refused, refusedTouched, _) = await run(app: app, refusing: [app])
        t.equal(refusedTouched, [app], "app recusado: nenhuma sobra é tocada")
        t.expect(!refused.appMoved && refused.appError != nil, "app recusado vira erro")
        t.expect(Uninstaller.message(for: refused, appName: "X", asked: 2)?.contains("Nenhuma sobra foi tocada") == true, "o erro diz que as sobras ficaram")

        let (partial, _, _) = await run(app: app, refusing: [files[0]])
        t.expect(Uninstaller.message(for: partial, appName: "X", asked: 2)?.contains("1 sobra: a.") == true, "sobra recusada aparece pelo nome")

        let (early, earlyTouched, _) = await run(app: app, cancelAfter: 0)
        t.expect(early.cancelled && !early.appMoved && earlyTouched.isEmpty, "cancelar antes do app não mexe em nada")
        let (late, lateTouched, _) = await run(app: app, cancelAfter: 2)
        t.expect(late.cancelled && late.appMoved && lateTouched == [app, files[0]], "cancelar no meio para no próximo item")

        let (gone, goneTouched, _) = await run(app: nil)
        t.expect(goneTouched == files && !gone.appMoved, "app que já saiu: só as sobras")
    }

    // MARK: - Reading apps from disk (throwaway bundles)

    private static func bundlesOnDisk(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            func makeBundle(_ path: String, _ id: String, name: String) throws -> URL {
                let url = dir.appendingPathComponent(path)
                try FS.fm.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
                try write(["CFBundleIdentifier": id, "CFBundleName": name], to: url.appendingPathComponent("Contents/Info.plist"))
                return url
            }
            let app = try makeBundle("Vendor/Real App.app", "com.x.App", name: "App")
            _ = try makeBundle("Vendor/Real App.app/Contents/PlugIns/W.appex", "com.x.App.widget", name: "W")
            _ = try makeBundle("Vendor/Real App.app/Contents/Library/LoginItems/H.app", "com.x.Helper", name: "H")
            _ = try makeBundle("Vendor/Real App.app/Contents/Frameworks/U.framework/Helpers/Up.app", "com.z.Updater", name: "Up")
            let link = dir.appendingPathComponent("Real App.app")
            try FS.fm.createSymbolicLink(at: link, withDestinationURL: app)

            t.equal(Set(AppsScanner.applicationURLs(in: [dir]).map(\.lastPathComponent)).count, 1, "atalho e original têm o mesmo nome")
            t.equal(AppsScanner.applicationURLs(in: [dir]).count, 2, "acha o atalho e o app dentro da subpasta")
            t.expect(AppsScanner.aliasTarget(of: link).map { AppsScanner.samePlace($0, app) } == true, "atalho aponta para o app")
            t.equal(AppsScanner.aliasTarget(of: app), nil, "o app de verdade não é atalho")
            t.equal(AppBundleInfo(at: app).names, ["App", "Real App"], "nomes do app")
            t.equal(AppBundleInfo.embeddedIdentifiers(in: app).sorted(), ["com.x.App.widget", "com.x.Helper"], "ajudantes do app, sem os de bibliotecas")
            t.expect(AppBundleInfo.embeddedIdentifiers(in: app, includingFrameworks: true).contains("com.z.Updater"), "bibliotecas contam para proteger outros apps")
            t.expect(AppsScanner.isInside(app.path + "/Contents/MacOS/x", app) && !AppsScanner.isInside(app.path + "Pro/x", app), "dentro do app, não só com o começo igual")

            let data = dir.appendingPathComponent("dados")
            try FS.fm.createDirectory(at: data, withIntermediateDirectories: true)
            try Data(count: 50_000).write(to: data.appendingPathComponent(".oculto"))
            t.expect(AppsScanner.fullSize(of: data) >= 50_000, "tamanho conta arquivos ocultos")
        }
    }

    // MARK: - launchctl

    /// Real output of `launchctl print-disabled gui/501`, shortened.
    private static let printDisabled = """
        \tdisabled services = {
        \t\t"com.docker.helper" => enabled
        \t\t"com.apple.FolderActionsDispatcher" => disabled
        \t\t"antigo.ligado" => false
        \t\t"antigo.desligado" => true
        \t}
        """

    private static func launchctlParsing(_ t: CheckRun) {
        let states = LaunchAgentControl.parseDisabled(printDisabled)
        t.equal(states, ["com.docker.helper": false, "com.apple.FolderActionsDispatcher": true, "antigo.ligado": false, "antigo.desligado": true], "lê ligado e desligado, no formato novo e no antigo")
        t.equal(LaunchAgentControl.parseDisabled("Bad request."), [:], "saída de erro não vira estado")
        t.equal(LaunchAgentControl.disabledArguments(domain: "gui/501"), ["print-disabled", "gui/501"], "comando que lê o estado")
    }

    private static func launchctlCommands(_ t: CheckRun) async {
        /// Stands in for launchd; nothing real is called.
        final class FakeLaunchd {
            var loaded: Set<String> = []
            var refuses: Set<String> = []
            var ignoresBootout = false
            var calls: [[String]] = []
            func run(_ a: [String]) -> ShellRunner.Result {
                if a[0] != "print" { calls.append(a) }
                if refuses.contains(a[0]) { return .init(exitCode: 5, output: "erro de teste\n") }
                switch a[0] {
                case "print": return .init(exitCode: loaded.contains(a[1]) ? 0 : 113, output: "")
                case "bootout": if !ignoresBootout { loaded.remove(a[1]) }; return .init(exitCode: 36, output: "")
                default: return .init(exitCode: 0, output: "")
                }
            }
            var control: LaunchAgentControl { LaunchAgentControl(uid: 501, launchctl: run, pause: {}) }
        }
        func failure(_ body: () throws -> Void) -> LaunchAgentControl.Failure? {
            do { try body(); return nil } catch { return error as? LaunchAgentControl.Failure }
        }
        let plist = URL(fileURLWithPath: "/teste/arquivo.plist"), service = "gui/501/com.x.agent"

        let running = FakeLaunchd(); running.loaded = [service]
        t.equal(failure { try running.control.disable(label: "com.x.agent") }, nil, "desligar funciona mesmo com bootout em andamento (36)")
        t.equal(running.calls, [["disable", service], ["bootout", service]], "desligar: disable e bootout pelo identificador")

        let stopped = FakeLaunchd()
        try? stopped.control.disable(label: "com.x.agent")
        t.equal(stopped.calls, [["disable", service]], "desligar um agente parado não chama bootout")
        stopped.calls = []
        try? stopped.control.enable(label: "com.x.agent", plist: plist)
        t.equal(stopped.calls, [["enable", service], ["bootstrap", "gui/501", plist.path]], "ligar: enable antes do bootstrap")

        let stubborn = FakeLaunchd(); stubborn.loaded = [service]; stubborn.ignoresBootout = true
        t.equal(failure { try stubborn.control.disable(label: "com.x.agent") }, .stillRunning, "avisa quando continua aberto")
        let refusing = FakeLaunchd(); refusing.refuses = ["disable"]; refusing.loaded = [service]
        t.equal(failure { try refusing.control.disable(label: "com.x.agent") }, .refused("erro de teste"), "recusa aparece")
        t.equal(refusing.calls, [["disable", service]], "recusado: não derruba o agente")
        let unstartable = FakeLaunchd(); unstartable.refuses = ["bootstrap"]
        t.equal(failure { try unstartable.control.enable(label: "com.x.agent", plist: plist) }, .notStarted("erro de teste"), "avisa quando não abriu agora")

        await t.withTempFolder { dir in
            let old = dir.appendingPathComponent("DisabledLaunchAgents"), agents = dir.appendingPathComponent("LaunchAgents")
            try FS.fm.createDirectory(at: old, withIntermediateDirectories: true)
            let file = old.appendingPathComponent("outro-nome.plist")
            try write(["Label": "com.x.agent", "ProgramArguments": ["/bin/echo", "oi"], "Disabled": true], to: file)
            try write([:], to: old.appendingPathComponent("vazio.plist"))

            let moved = StartupItemsScanner.plists(in: old, kind: .agent, states: [:], movedAside: true)
            t.expect(moved.count == 2 && moved.allSatisfy { !$0.enabled && $0.movedAside }, "agentes movidos pela versão antiga aparecem desligados")
            t.equal(moved.first { $0.plistURL?.lastPathComponent == "outro-nome.plist" }?.label, "com.x.agent", "identificador vem de dentro do arquivo")
            t.expect(moved.first { $0.plistURL?.lastPathComponent == "vazio.plist" }?.isIgnored == true, "arquivo sem identificador é ignorado")

            let info = LaunchAgentControl.PlistInfo(at: file)
            t.equal(info.program, "/bin/echo", "programa do agente")
            t.expect(!LaunchAgentControl.isEnabled(info, states: [:]), "vale o Disabled do arquivo quando ninguém mudou")
            t.expect(LaunchAgentControl.isEnabled(info, states: ["com.x.agent": false]), "o que o usuário escolheu vale mais que o arquivo")

            let launchd = FakeLaunchd()
            let back = agents.appendingPathComponent("outro-nome.plist")
            t.equal(failure { try launchd.control.enableMovedAside(label: "com.x.agent", plist: file, into: agents) }, nil, "religa um agente movido")
            t.expect(FS.exists(back) && !FS.exists(file), "o arquivo volta para LaunchAgents")
            t.equal(launchd.calls, [["enable", service], ["bootstrap", "gui/501", back.path]], "e é carregado de lá")

            try write(["Label": "com.x.agent"], to: file)
            t.equal(failure { try launchd.control.enableMovedAside(label: "com.x.agent", plist: file, into: agents) }, .alreadyExists("outro-nome.plist"), "não passa por cima de um arquivo que já existe")
            t.expect(FS.exists(file), "e o antigo fica onde estava")
        }
    }

    // MARK: - Login items

    private static func loginItems(_ t: CheckRun) {
        let output = "Um, Dois\u{1F}/Applications/Um, Dois.app\u{1E}Sem Caminho\u{1F}\u{1E}\n"
        let items = StartupItemsScanner.parseLoginItems(output)
        t.equal(items.map(\.name), ["Um, Dois", "Sem Caminho"], "nome com vírgula é um item só")
        t.equal(items.map(\.path), ["/Applications/Um, Dois.app", nil], "caminho do item")
        t.equal(StartupItemsScanner.parseLoginItems("\n").count, 0, "lista vazia")
        let arguments = StartupItemsScanner.removeArguments(name: "A\" & quit & \"", path: nil)
        t.equal(Array(arguments.suffix(3)), ["--", "A\" & quit & \"", ""], "nome vai como argumento, fora do script")
        t.expect(StartupItemsScanner.automationMessage("execution error: Not authorized to send Apple events to System Events. (-1743)").contains("Automação"), "sem permissão: diz onde ligar")
    }

    private static func write(_ plist: [String: Any], to url: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
    }
}
