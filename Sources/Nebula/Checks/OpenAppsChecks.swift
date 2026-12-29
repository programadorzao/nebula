import AppKit

/// Checks for: apps abertos. Run with `Nebula --check openapps`.
///
/// Never closes an app of the user. The part that really closes one only
/// runs when NEBULA_TEST_APPS points to a folder with two throwaway apps:
/// Boa.app (closes when asked) and Teimosa.app (always refuses).
enum OpenAppsChecks {
    static func run(_ t: CheckRun) async {
        which(t)
        owners(t)
        numbers(t)
        order(t)
        real(t)
        loose(t)
        // This one first: without a window, macOS doesn't update its list of
        // apps after the first look.
        await closing(t)
        await ending(t)
    }

    private static func which(_ t: CheckRun) {
        func kind(_ policy: NSApplication.ActivationPolicy, _ id: String?, _ path: String, isSelf: Bool = false) -> OpenApp.Kind? {
            OpenApp.kind(policy: policy, bundleID: id, bundlePath: path, isSelf: isSelf)
        }
        t.equal(kind(.regular, "com.google.Chrome", "/Applications/Google Chrome.app"), .window, "app com janela aparece")
        t.equal(kind(.regular, "com.apple.Notes", "/System/Applications/Notes.app"), .window, "app da Apple com janela também")
        t.equal(kind(.accessory, "com.dropbox", "/Applications/Dropbox.app"), .background, "app da barra de menus vai para segundo plano")
        t.equal(kind(.accessory, "com.apple.dock", "/System/Library/CoreServices/Dock.app"), nil, "peça do macOS não aparece")
        t.equal(kind(.accessory, nil, ""), nil, "sem endereço conhecido não aparece")
        t.equal(kind(.prohibited, "com.x", "/Applications/X.app"), nil, "processo sem interface não aparece")
        t.equal(kind(.regular, "com.apple.finder", "/System/Library/CoreServices/Finder.app"), nil, "Finder não aparece")
        t.equal(kind(.regular, "local.nebula", "/Applications/Nebula.app"), nil, "o Nebula instalado não aparece")
        t.equal(kind(.regular, nil, "", isSelf: true), nil, "nem este processo")

        t.expect(OpenApp.isInside("/Applications/A.app/Contents/Helper.app", anyOf: ["/Applications/A.app"]), "ajudante dentro do app conta como o app")
        t.expect(!OpenApp.isInside("/Applications/A.app", anyOf: ["/Applications/A.app"]), "o app não está dentro dele mesmo")
        t.expect(!OpenApp.isInside("/Applications/A.app2/B.app", anyOf: ["/Applications/A.app"]), "nome parecido não é estar dentro")
        t.expect(!OpenApp.isInside("/Applications/B.app", anyOf: [""]), "endereço vazio não engole ninguém")
    }

    private static func process(_ pid: pid_t, _ parent: pid_t, _ path: String) -> RunningProcess {
        RunningProcess(pid: pid, parent: parent, startedAt: Date(timeIntervalSince1970: 0), path: path)
    }
    private static let apps = [
        AppUsage.AppProcess(pid: 10, bundlePath: "/Applications/Chrome.app"),
        AppUsage.AppProcess(pid: 20, bundlePath: "/Applications/Terminal.app"),
        AppUsage.AppProcess(pid: 30, bundlePath: "/Applications/Xcode.app"),
        AppUsage.AppProcess(pid: 40, bundlePath: "/Applications/Xcode.app/Contents/Simulator.app"),
    ]
    private static let processes = [
        process(10, 1, "/Applications/Chrome.app/Contents/MacOS/Chrome"),
        process(11, 10, "/Applications/Chrome.app/Contents/Helper"),
        process(12, 1, "/Applications/Chrome.app/Contents/Updater"),
        process(20, 1, "/Applications/Terminal.app/Contents/MacOS/Terminal"),
        process(21, 20, "/bin/zsh"),
        process(22, 21, "/usr/bin/swift"),
        process(30, 1, "/Applications/Xcode.app/Contents/MacOS/Xcode"),
        process(40, 30, "/Applications/Xcode.app/Contents/Simulator.app/Contents/MacOS/Simulator"),
        process(41, 1, "/Applications/Xcode.app/Contents/Simulator.app/Contents/helper"),
        process(50, 1, "/usr/libexec/algo"),
        process(51, 1, "/Applications/Chrome.app.old/x"),
        process(60, 61, "/a"), process(61, 60, "/b"),
    ]

    private static func owners(_ t: CheckRun) {
        let o = AppUsage.owners(of: processes, apps: apps)
        t.equal(o[10], 10, "o app é dono dele mesmo")
        t.equal(o[11], 10, "ajudante aberto pelo app")
        t.equal(o[12], 10, "ajudante solto, mas dentro do app")
        t.equal(o[22], 20, "comando do Terminal conta no Terminal")
        t.equal(o[40], 40, "app aberto por outro app conta separado")
        t.equal(o[41], 40, "ajudante vai para o app mais de dentro")
        t.equal(o[50], nil, "processo do sistema não é de ninguém")
        t.equal(o[51], nil, "pasta de nome parecido não conta")
        t.equal(o[60], nil, "processos em círculo não travam a conta")
    }

    private static func numbers(_ t: CheckRun) {
        let start = Date(timeIntervalSince1970: 1000)
        func sample(_ after: TimeInterval, _ times: [pid_t: TimeInterval]) -> AppUsage.Sample {
            AppUsage.sample(processes: processes, apps: apps, at: start.addingTimeInterval(after)) { pid in
                times[pid].map { ProcessUsage(memory: 100, cpuTime: $0) }
            }
        }
        let first = sample(0, [10: 50, 11: 5, 20: 9]), second = sample(2, [10: 51, 11: 6, 12: 300, 20: 1])
        t.equal(first.memory[10], 200, "memória soma o app e os ajudantes")
        t.equal(first.memory[30], nil, "sem leitura, sem número")
        let cpu = AppUsage.cpu(from: first, to: second)
        t.equal(cpu[10], 100, "2 s de trabalho em 2 s são 100%, e quem acabou de aparecer não conta")
        t.equal(cpu[20], 0, "número de processo reaproveitado não dá valor negativo")
        t.equal(AppUsage.cpu(from: first, to: first), [:], "sem tempo entre as leituras, sem porcentagem")
    }

    private static func order(_ t: CheckRun) {
        func app(_ pid: pid_t, _ name: String, _ memory: Int64, _ cpu: Double?) -> OpenApp {
            OpenApp(pid: pid, name: name, bundlePath: "", kind: .window, openedAt: nil, icon: nil, memory: memory, cpu: cpu)
        }
        let list = [app(1, "beta", 5, 1), app(2, "Álamo", 9, nil), app(3, "casa", 5, 80)]
        t.equal(OpenAppSort.memory.sorted(list).map(\.pid), [2, 1, 3], "por memória, com empate pelo nome")
        t.equal(OpenAppSort.cpu.sorted(list).map(\.pid), [3, 1, 2], "por processador")
        t.equal(OpenAppSort.name.sorted(list).map(\.pid), [2, 1, 3], "por nome, sem ligar para acento")
        let new = [app(4, "novo", 99, 0), app(3, "casa", 70, 0), app(1, "beta", 5, 1)]
        let kept = OpenAppSort.keepingOrder(new, of: list)
        t.equal(kept.map(\.pid), [1, 3, 4], "com o mouse em cima ninguém troca de lugar")
        t.equal(kept[1].memory, 70, "mas os números mudam")
    }

    private static func real(_ t: CheckRun) {
        let own = ProcessTable.usage(of: getpid())
        t.expect((own?.memory ?? 0) > 1_000_000, "lê a memória deste processo")
        // Against the system's own count, so a busy Mac doesn't fail it.
        let end = Date().addingTimeInterval(0.3)
        var x = 0.0
        while Date() < end { x += 1 }
        var expected = rusage()
        getrusage(RUSAGE_SELF, &expected)
        let seconds = Double(expected.ru_utime.tv_sec + expected.ru_stime.tv_sec) + Double(expected.ru_utime.tv_usec + expected.ru_stime.tv_usec) / 1_000_000
        let read = ProcessTable.usage(of: getpid())?.cpuTime ?? 0
        t.expect(x > 0 && seconds > 0.02 && abs(read - seconds) < 0.05, "tempo de processador bate com o do sistema (\(String(format: "%.2f e %.2f", read, seconds)))")
        t.equal(ProcessTable.usage(of: 1), nil, "não lê processo de outro usuário")
        let memory = MacMemory.now()
        t.expect(memory.map { $0.used > $0.total / 20 && $0.used <= $0.total } ?? false, "memória do Mac faz sentido")
        t.expect(ProcessTable.withPaths().contains { $0.pid == getpid() && !$0.path.isEmpty }, "a lista leve traz o endereço")
    }

    private static func loose(_ t: CheckRun) {
        let list = [
            process(100, 1, "/Users/x/Library/Android/sdk/emulator/qemu"),
            process(101, 100, "/Users/x/Library/Android/sdk/emulator/helper"),
            process(110, 1, "/opt/homebrew/bin/tmux"), process(111, 110, "/bin/zsh"), process(112, 111, "/opt/homebrew/bin/node"),
            process(113, 112, "/opt/homebrew/bin/esbuild"),
            process(120, 1, "/System/Library/algo"), process(121, 1, "/usr/libexec/algo"), process(122, 1, ""),
            process(130, 1, "/Applications/Nebula.app/Contents/PlugIns/w"),
            process(140, 1, "/x/nebula"), process(141, 140, "/bin/sleep"),
            process(150, 1, "/x/de-um-app"),
            process(160, 161, "/a"), process(161, 160, "/b"),
        ]
        let groups = LooseProcesses.groups(in: list, owned: [150], selfPID: 140)
        t.equal(groups[100]?.map(\.pid), [100, 101], "quem ele abriu entra no grupo")
        t.equal(groups[112]?.map(\.pid), [112, 113], "comando dentro do tmux é um grupo próprio")
        t.equal(groups[110]?.map(\.pid), [110], "e o tmux não leva os comandos junto")
        t.expect([120, 121, 122].allSatisfy { groups[$0] == nil }, "peças do macOS ficam de fora")
        t.expect([130, 140, 141].allSatisfy { groups[$0] == nil }, "o Nebula e o que ele abre também")
        t.expect(groups[150] == nil, "o que já é de um app não repete")
        t.expect(groups.values.joined().contains { $0.pid == 160 }, "processos em círculo não travam")

        t.expect(LooseProcesses.isHeavy(memory: 4 << 30, cpu: nil), "4 GB é pesado")
        t.expect(LooseProcesses.isHeavy(memory: 0, cpu: 80), "80% de um núcleo é pesado")
        t.expect(!LooseProcesses.isHeavy(memory: 50 << 20, cpu: 3), "50 MB parado não é")

        t.equal(LooseProcesses.describe(list[0]).name, "Emulador Android", "nome que dá para reconhecer")
        var gradle = process(1, 1, "/usr/bin/java")
        gradle.arguments = ["java", "-Xmx4g", "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "9.9.4"]
        t.equal(LooseProcesses.describe(gradle).name, "Gradle", "o Gradle parado também")
        var secret = process(1, 1, "/opt/homebrew/bin/node")
        secret.arguments = ["node", "server.js", "--token=abc123"]
        let shown = LooseProcesses.describe(secret)
        t.expect(!"\(shown)".contains("abc123"), "nunca mostra senha ou token")
        t.equal(LooseProcesses.describe(process(1, 1, "/Applications/Foo.app/Contents/MacOS/up")).detail, "parte do Foo", "diz de que app é")
    }

    /// Ends real processes, all started right here.
    @MainActor
    private static func ending(_ t: CheckRun) async {
        /// Started by a shell that leaves at once, so it belongs to no one.
        func start(_ command: String) -> pid_t? {
            let shell = Process(), pipe = Pipe()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = ["-c", "\(command) >/dev/null 2>&1 & echo $!"]
            shell.standardOutput = pipe
            guard (try? shell.run()) != nil else { return nil }
            shell.waitUntilExit()
            return pid_t(String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let good = start("/bin/sleep 40"), stubborn = start("/usr/bin/perl -e '$SIG{TERM}=\"IGNORE\"; fork; sleep 40'")
        defer { for pid in [good, stubborn].compactMap({ $0 }) where ProcessTable.startDate(of: pid) != nil { kill(pid, SIGKILL) } }
        guard let good, let stubborn else { return t.expect(false, "abre os processos de teste") }
        try? await Task.sleep(for: .milliseconds(400))
        let model = OpenAppsModel()
        await model.refresh()
        t.expect(model.apps?.contains { $0.pid == good } == false, "processo leve não aparece")
        model.isHeavy = { _, _ in true }
        await model.refresh()
        func row(_ pid: pid_t) -> OpenApp? { model.apps?.first { $0.pid == pid } }
        guard let first = row(good), let second = row(stubborn) else { return t.expect(false, "os processos de teste aparecem") }
        t.equal(first.kind, .process, "aparece como processo")
        let children = ProcessTable.withPaths().filter { $0.parent == stubborn }
        t.equal(children.count, 1, "o teimoso abriu mais um")

        model.close(first)
        model.close(second)
        try? await Task.sleep(for: .seconds(1))
        await model.refresh()
        t.expect(row(good) == nil && ProcessTable.startDate(of: good) == nil, "Fechar encerra o processo")
        t.expect(row(stubborn) != nil, "quem ignora continua")
        t.expect(model.refused(second, now: Date().addingTimeInterval(OpenAppsModel.patience)), "e a tela avisa")
        model.force(second)
        try? await Task.sleep(for: .seconds(1))
        await model.refresh()
        t.expect(row(stubborn) == nil && ProcessTable.startDate(of: stubborn) == nil, "Forçar encerra quem ignorou")
        t.expect(children.allSatisfy { ProcessTable.startDate(of: $0.pid) != $0.startedAt }, "junto com o que ele abriu")
        t.expect(model.closing.isEmpty, "e nada fica marcado como fechando")
    }

    @MainActor
    private static func closing(_ t: CheckRun) async {
        guard let folder = ProcessInfo.processInfo.environment["NEBULA_TEST_APPS"] else { return }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.createsNewApplicationInstance = true
        let model = OpenAppsModel()
        var opened: [String: NSRunningApplication] = [:]
        for name in ["Boa", "Teimosa"] {
            opened[name] = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: folder).appendingPathComponent("\(name).app"), configuration: options)
        }
        defer { opened.values.filter { ProcessTable.startDate(of: $0.processIdentifier) != nil }.forEach { $0.forceTerminate() } }
        try? await Task.sleep(for: .seconds(1))
        await model.refresh()
        func row(_ name: String) -> OpenApp? { model.apps?.first { $0.pid == opened[name]?.processIdentifier } }
        func isOpen(_ app: OpenApp) -> Bool { ProcessTable.startDate(of: app.pid) == app.openedAt }
        guard let good = row("Boa"), let stubborn = row("Teimosa") else { return t.expect(false, "os apps de teste aparecem na lista") }
        t.equal(good.kind, .background, "app sem Dock aparece em segundo plano")
        t.expect(good.memory > 0, "com memória")

        model.close(good)
        model.close(stubborn)
        try? await Task.sleep(for: .seconds(2))
        await model.refresh()
        t.expect(!isOpen(good) && row("Boa") == nil, "Fechar fecha e tira da lista")
        t.expect(isOpen(stubborn) && row("Teimosa") != nil, "quem recusa continua aberto")
        t.expect(!model.refused(stubborn), "e no começo só diz que está fechando")
        t.expect(model.refused(stubborn, now: Date().addingTimeInterval(OpenAppsModel.patience)), "depois avisa que não fechou")
        model.close(good)
        t.equal(model.closing[good.pid], nil, "clicar num app que já saiu não faz nada")

        model.force(stubborn)
        try? await Task.sleep(for: .seconds(1))
        await model.refresh()
        t.expect(!isOpen(stubborn) && row("Teimosa") == nil, "Forçar encerra quem recusou")
        t.expect(model.closing.isEmpty, "e não sobra nada marcado como fechando")
    }
}
