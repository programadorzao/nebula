import AppKit
import Carbon
import ServiceManagement

/// Checks for: barra de menus. Run with `Nebula --check menubar`.
/// Never registers the login item, quits, locks or opens a window.
enum MenuBarChecks {
    static func run(_ t: CheckRun) async {
        status(t)
        when(t)
        quitQuestion(t)
        quitDecision(t)
        quitEvent(t)
        launch(t)
        loginItem(t)
        await widgetProcess(t)
    }

    private static func widgetProcess(_ t: CheckRun) async {
        let path = "/Applications/Nebula.app/Contents/PlugIns/NebulaWidgets.appex/Contents/MacOS/NebulaWidgets"
        func process(_ pid: pid_t, _ path: String, _ date: Date) -> RunningProcess {
            RunningProcess(pid: pid, parent: 1, startedAt: date, path: path)
        }
        let list = [process(1, path, date(28, 10)), process(2, path, date(28, 15)), process(3, "/x/NebulaWidgets", date(28, 10))]
        t.equal(WidgetProcess.outdated(list, executable: path, replacedAt: now).map(\.pid), [1],
                "widgets: só o processo do próprio app, de antes da troca, é encerrado")

        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["40"]
        guard (try? sleeper.run()) != nil else { return t.expect(false, "não abriu o processo de teste") }
        let mine = ProcessTable.withPaths().filter { $0.pid == sleeper.processIdentifier }
        let old = WidgetProcess.outdated(mine, executable: "/bin/sleep", replacedAt: Date().addingTimeInterval(1))
        t.equal(old.count, 1, "widgets: reconhece um processo de verdade pelo caminho")
        await WidgetProcess.end(old)
        t.expect(ProcessTable.startDate(of: sleeper.processIdentifier) == nil, "widgets: o processo antigo é encerrado")
        if sleeper.isRunning { sleeper.terminate() }
    }

    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return c
    }()
    private static func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private static let now = date(28, 14)
    private static func session(until end: Date?) -> AwakeSession {
        AwakeSession(choice: end == nil ? .unlimited : .until, endsAt: end, screenMode: .allOn, label: nil)
    }

    private static func status(_ t: CheckRun) {
        let wake = ScheduledWake(pid: 1, startedAt: now, endsAt: date(28, 14, 15))
        func current(_ s: AwakeSession?, _ w: ScheduledWake? = nil, _ l: Set<LockComponent> = []) -> MenuBarStatus {
            .current(session: s, scheduledWake: w, locked: l, now: now)
        }
        t.equal(current(nil), .idle, "nada ligado: parado")
        t.equal(current(session(until: date(28, 15))), .awake(until: date(28, 15)), "sessão com tempo")
        t.equal(current(session(until: nil), wake), .awake(until: nil), "a sessão do usuário vem antes da do agendamento")
        t.equal(current(session(until: now)), .idle, "sessão que acabou agora não conta")
        t.equal(current(session(until: date(28, 13)), wake), .scheduledWake(until: wake.endsAt), "sessão vencida dá lugar à do agendamento")
        t.equal(current(session(until: nil), wake, [.keyboard]), .locked([.keyboard]), "bloqueio vem primeiro")

        let states: [MenuBarStatus] = [.awake(until: nil), .awake(until: now), .scheduledWake(until: now), .locked([.screen])]
        for state in states { t.expect(state.systemImage != MenuBarStatus.idle.systemImage, "o ícone muda em \(state)") }
        for state in states + [.idle] {
            t.expect(NSImage(systemSymbolName: state.systemImage, accessibilityDescription: nil) != nil, "o símbolo \(state.systemImage) existe")
        }

        func title(_ s: MenuBarStatus) -> String { s.title(now: now, calendar: calendar) }
        t.equal(title(.idle), "Nebula", "título parado")
        t.equal(title(.awake(until: nil)), "Nebula: Mac acordado, sem limite", "título sem limite")
        t.equal(title(.awake(until: date(28, 15, 30))), "Nebula: Mac acordado até 15:30", "título com hora")
        t.equal(title(.scheduledWake(until: date(28, 14, 15))), "Nebula: acordado pelo agendamento até 14:15", "título do agendamento")
        t.equal(title(.scheduledWake(until: date(28, 13))), "Nebula: acordado pelo agendamento", "não mostra hora que já passou")
        t.equal(title(.locked([.keyboard, .mouse])), "Nebula: Teclado + Mouse bloqueados", "título do bloqueio")
    }

    private static func when(_ t: CheckRun) {
        func text(_ d: Date, today: Bool = false) -> String { ShortWhen.text(d, now: now, calendar: calendar, sayToday: today) }
        t.equal(text(date(28, 23)), "23:00", "hoje só com a hora")
        t.equal(text(date(28, 23), today: true), "hoje às 23:00", "hoje por extenso")
        t.equal(text(date(29, 7)), "amanhã às 07:00", "amanhã")
        t.expect(text(date(31, 7)).hasSuffix("31/12 às 07:00"), "outro dia mostra a data")
    }

    private static func quitQuestion(_ t: CheckRun) {
        func about(_ s: AwakeSession?, _ l: Set<LockComponent> = []) -> QuitQuestion? {
            .about(session: s, locked: l, now: now, calendar: calendar)
        }
        t.equal(about(nil), nil, "sem nada ativo, sai sem perguntar")
        t.equal(about(session(until: now)), nil, "sessão que já acabou não pergunta")
        t.expect(about(session(until: date(28, 16)))?.detail.contains("até 16:00") == true, "diz até quando ia a sessão")
        t.expect(about(session(until: nil))?.detail.contains("sem limite") == true, "diz que era sem limite")
        let lock = about(nil, [.screen])
        t.expect(lock?.detail.contains("Tela bloqueada") == true, "diz qual bloqueio termina")
        t.expect(lock?.detail.contains("Manter acordado") == false, "só fala do que vai parar")
        let both = about(session(until: nil), [.mouse])
        t.expect(both?.detail.contains("Manter acordado") == true && both?.detail.contains("Mouse bloqueado") == true, "uma pergunta só para os dois")
    }

    private static func quitDecision(_ t: CheckRun) {
        let q = QuitQuestion(title: "t", detail: "d")
        func decide(leaving: Bool = false, confirmed: Bool = false, asking: Bool = false, _ question: QuitQuestion?) -> QuitGuard.Decision {
            QuitGuard.decide(systemIsLeaving: leaving, confirmed: confirmed, asking: asking, question: question)
        }
        t.equal(decide(nil), .quit, "nada ativo: sai")
        t.equal(decide(q), .ask(q), "algo ativo: pergunta")
        t.equal(decide(asking: true, q), .stay, "não pergunta duas vezes ao mesmo tempo")
        t.equal(decide(confirmed: true, q), .quit, "confirmado: sai sem perguntar de novo")
        t.equal(decide(leaving: true, q), .quit, "encerrar a sessão do Mac nunca espera")
        t.equal(decide(leaving: true, asking: true, q), .quit, "nem com a pergunta já aberta")
        t.equal(decide(asking: true, nil), .quit, "o que estava ativo acabou com a pergunta aberta: sai")
    }

    /// Built here, never sent.
    private static func event(_ id: Int, reason: Int? = nil, asParameter: Bool = false, launch: Int? = nil) -> NSAppleEventDescriptor {
        let e = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(id), targetDescriptor: nil,
                                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let reason {
            let value = NSAppleEventDescriptor(enumCode: OSType(reason)), key = AEKeyword(kAEQuitReason)
            if asParameter { e.setParam(value, forKeyword: key) } else { e.setAttribute(value, forKeyword: key) }
        }
        if let launch { e.setParam(NSAppleEventDescriptor(enumCode: OSType(launch)), forKeyword: AEKeyword(keyAEPropData)) }
        return e
    }

    private static func quitEvent(_ t: CheckRun) {
        t.expect(!QuitGuard.isSystemLeaving(nil), "⌘Q (sem evento) é do usuário")
        t.expect(!QuitGuard.isSystemLeaving(event(Int(kAEQuitApplication))), "Encerrar do Dock (sem motivo) é do usuário")
        for (name, reason) in [("encerrar sessão", Int(kAEReallyLogOut)), ("reiniciar", Int(kAERestart)), ("desligar", Int(kAEShutDown)), ("motivo desconhecido", 0x3F3F3F3F)] {
            t.expect(QuitGuard.isSystemLeaving(event(Int(kAEQuitApplication), reason: reason)), "\(name) é do sistema")
            t.expect(QuitGuard.isSystemLeaving(event(Int(kAEQuitApplication), reason: reason, asParameter: true)), "\(name) como parâmetro também")
        }
        t.expect(!QuitGuard.isSystemLeaving(event(Int(kAEOpenApplication), reason: Int(kAEShutDown))), "outro evento não vale como saída")
    }

    private static func launch(_ t: CheckRun) {
        t.expect(!AppLaunch.opensWindow(atLogin: true, menuBarOn: true), "no login, com a barra de menus, a janela fica fechada")
        t.expect(AppLaunch.opensWindow(atLogin: true, menuBarOn: false), "no login, sem a barra de menus, a janela abre")
        t.expect(AppLaunch.opensWindow(atLogin: false, menuBarOn: true), "aberto pelo usuário, a janela abre")
        t.expect(AppLaunch.isLoginLaunch(event(Int(kAEOpenApplication), launch: Int(keyAELaunchedAsLogInItem))), "reconhece a abertura no login")
        t.expect(!AppLaunch.isLoginLaunch(event(Int(kAEOpenApplication))), "abertura comum não é login")
        t.expect(!AppLaunch.isLoginLaunch(event(Int(kAEOpenApplication), launch: Int(keyAELaunchedAsServiceItem))), "abertura por serviço não é login")
        t.expect(!AppLaunch.isLoginLaunch(nil), "sem evento (aberto por um link) não é login")
    }

    private static func loginItem(_ t: CheckRun) {
        t.equal(LoginItem.State(.enabled), .on, "ligado")
        t.equal(LoginItem.State(.requiresApproval), .needsApproval, "falta aprovar nos Ajustes")
        t.equal(LoginItem.State(.notRegistered), .off, "desligado")
        t.equal(LoginItem.State(.notFound), .off, "nunca registrado conta como desligado")
        t.equal(LoginItem.problem(wanted: true, state: .on, failure: nil), nil, "ligou")
        t.equal(LoginItem.problem(wanted: true, state: .needsApproval, failure: "negado"), nil, "esperando aprovação não é erro")
        t.equal(LoginItem.problem(wanted: false, state: .off, failure: "não existe"), nil, "desligar o que já estava desligado não é erro")
        t.expect(LoginItem.problem(wanted: true, state: .off, failure: "assinatura")?.contains("assinatura") == true, "falha ao ligar mostra o motivo")
        t.expect(LoginItem.problem(wanted: false, state: .on, failure: nil) != nil, "falha ao desligar aparece")
    }
}
