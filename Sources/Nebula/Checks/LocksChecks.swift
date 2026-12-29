import CoreGraphics
import AppKit

/// Checks for: bloqueios e links nebula://. Run with `Nebula --check locks`.
/// Only rules and parsing: nothing here starts a tap, a hot key or a window.
enum LocksChecks {
    static func run(_ t: CheckRun) async {
        links(t)
        code(t)
        endDate(t)
        clock(t)
        starting(t)
        exits(t)
        combo(t)
    }

    private static let good = String(repeating: "a1", count: 32)

    private static func links(_ t: CheckRun) {
        func parse(_ s: String, code: String? = good) -> NebulaLink { NebulaLink.parse(URL(string: s)!, code: code) }
        let c = "?c=\(good)"
        let wrong = "?c=" + String(repeating: "a2", count: 32)

        t.equal(parse("nebula://open/disks"), .open(.disks), "open não precisa de código")
        t.equal(parse("nebula://open/nada"), .ignore, "open com canal desconhecido não faz nada")

        for mode in LockMode.allCases {
            t.equal(parse("nebula://lock/\(mode.rawValue)\(c)"), .lock(mode), "lock/\(mode.rawValue) com código bloqueia")
            t.equal(parse("nebula://lock/\(mode.rawValue)"), .open(.protection), "lock/\(mode.rawValue) sem código só abre a tela")
        }
        t.equal(parse("nebula://lock/all\(wrong)"), .open(.protection), "código errado só abre a tela")
        t.equal(parse("nebula://lock/all?c="), .open(.protection), "código vazio só abre a tela")
        t.equal(parse("nebula://lock/all\(c)&c=x"), .open(.protection), "código repetido só abre a tela")
        t.equal(parse("nebula://lock/all\(c)", code: nil), .open(.protection), "sem código guardado, nada é autorizado")
        t.equal(parse("nebula://lock/all?c=", code: ""), .open(.protection), "código guardado vazio não vale")
        t.equal(parse("nebula://lock/tudo\(c)"), .open(.protection), "modo desconhecido só abre a tela")
        t.equal(parse("nebula://lock\(c)"), .open(.protection), "lock sem modo só abre a tela")
        t.equal(parse("nebula://lock/all/x\(c)"), .open(.protection), "caminho a mais só abre a tela")

        t.equal(parse("nebula://awake/off\(c)"), .awakeStop, "awake/off desliga")
        t.equal(parse("nebula://awake/forever\(c)"), .awakeStart(minutes: nil), "awake/forever sem limite")
        t.equal(parse("nebula://awake/1\(c)"), .awakeStart(minutes: 1), "1 minuto vale")
        t.equal(parse("nebula://awake/1440\(c)"), .awakeStart(minutes: 1440), "1440 minutos valem")
        for bad in ["0", "-5", "1441", "99999999999999999999999", "9223372036854775807", "+30", "3.5", "abc", ""] {
            t.equal(parse("nebula://awake/\(bad)\(c)"), .open(.awake), "awake/\(bad) só abre a tela")
        }
        for value in ["off", "forever", "30"] {
            t.equal(parse("nebula://awake/\(value)"), .open(.awake), "awake/\(value) sem código só abre a tela")
            t.equal(parse("nebula://awake/\(value)\(wrong)"), .open(.awake), "awake/\(value) com código errado só abre a tela")
        }
        t.equal(parse("nebula://apagar/tudo\(c)"), .ignore, "destino desconhecido não faz nada")
        t.equal(parse("https://lock/all\(c)"), .ignore, "outro esquema não faz nada")
    }

    private static func code(_ t: CheckRun) {
        let a = SharedStore.newLinkCode(), b = SharedStore.newLinkCode()
        t.expect(SharedStore.isUsableLinkCode(a) && a != b, "código criado tem o tamanho certo e muda a cada vez")
        t.equal(NebulaLink.parse(SharedStore.linkURL("lock/mouse", code: a), code: a), .lock(.mouse), "link do widget é aceito pelo app")
        t.equal(NebulaLink.parse(SharedStore.linkURL("lock/mouse", code: a), code: b), .open(.protection), "link com código antigo não vale")
        t.equal(SharedStore.linkURL("lock/mouse", code: nil).absoluteString, "nebula://lock/mouse", "sem código o link ainda abre a tela")
        t.expect(!SharedStore.isAuthorised(String(good.dropLast()), expected: good), "código cortado não vale")
        t.expect(!SharedStore.isAuthorised(nil, expected: nil), "nada contra nada não vale")
    }

    private static func endDate(_ t: CheckRun) {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func end(_ c: Set<LockComponent>, auto: Bool, seconds: Double = 60, secure: Bool = false, current: Date? = nil) -> TimeInterval? {
            LockPlan.endDate(components: c, autoUnlock: auto, seconds: seconds, secureInput: secure, current: current, now: now)
                .map { $0.timeIntervalSince(now) }
        }
        t.equal(end([.keyboard], auto: true, seconds: 90), 90, "com tempo ligado, termina no tempo escolhido")
        t.equal(end([.keyboard], auto: false), nil, "Teclado sem tempo fica sem limite")
        t.equal(end([.mouse], auto: false), nil, "Mouse sem tempo fica sem limite")
        t.equal(end([.screen], auto: false), nil, "Tela sem tempo fica sem limite")
        t.equal(end(LockMode.all.components, auto: false, seconds: 45), 45, "Geral força o tempo salvo")
        t.equal(end([.keyboard, .mouse], auto: false), 60, "Teclado e Mouse somados também forçam o tempo")
        t.equal(end([.mouse], auto: false, secure: true), 60, "Mouse com campo de senha ativo força o tempo")
        t.equal(end([.mouse, .screen], auto: true, current: now.addingTimeInterval(5)), 60, "somar um bloqueio recomeça o tempo para todos")
        t.equal(end([.mouse, .screen], auto: false, current: now.addingTimeInterval(5)), 5, "limite que já corria não é perdido")
        t.equal(end([.keyboard], auto: true, seconds: 1e12), 300, "tempo enorme é limitado")
        t.equal(end([.keyboard], auto: true, seconds: -1), 15, "tempo negativo é limitado")
        t.equal(LockPlan.validSeconds(.nan), 60, "tempo inválido volta ao padrão")
        t.equal(LockPlan.validSeconds(nil), 60, "sem nada salvo, 60 segundos")
    }

    private static func clock(_ t: CheckRun) {
        let start = Date(timeIntervalSince1970: 1_000_000), end = start.addingTimeInterval(60)
        func at(_ s: TimeInterval) -> Date { start.addingTimeInterval(s) }
        t.equal(LockCountdown.status(lockedAt: start, endsAt: end, now: start), "Desbloqueia sozinho em 01:00", "contagem começa no total")
        t.equal(LockCountdown.clock(lockedAt: start, endsAt: end, now: at(59.5)), "00:01", "00:00 só quando acabou")
        t.equal(LockCountdown.clock(lockedAt: start, endsAt: end, now: at(500)), "00:00", "hora passada não quebra a contagem")
        t.equal(LockCountdown.status(lockedAt: start, endsAt: nil, now: at(75)), "Bloqueado há 01:15", "sem limite, conta para cima")
        t.expect(!LockCountdown.isOver(endsAt: end, setAt: start, now: at(59.9)), "não destrava antes da hora")
        t.expect(LockCountdown.isOver(endsAt: end, setAt: start, now: end), "destrava na hora marcada")
        t.expect(LockCountdown.isOver(endsAt: end, setAt: start, now: at(9_000)), "destrava ao acordar depois da hora")
        t.expect(LockCountdown.isOver(endsAt: end, setAt: start, now: at(-3_600)), "relógio atrasado não prende o usuário")
        t.expect(!LockCountdown.isOver(endsAt: end, setAt: start, now: at(-1)), "ajuste pequeno do relógio não destrava")
        t.expect(!LockCountdown.isOver(endsAt: nil, setAt: start, now: at(9_000)), "sem limite não acaba por tempo")
    }

    private static func starting(_ t: CheckRun) {
        t.equal(LockPlan.refusal(adding: [.keyboard], hasPermission: false, secureInput: false), .missingPermission, "Teclado sem permissão é recusado com aviso")
        t.equal(LockPlan.refusal(adding: [.screen], hasPermission: false, secureInput: true), nil, "Tela não precisa de nada")
        t.equal(LockPlan.refusal(adding: LockMode.all.components, hasPermission: true, secureInput: true), .secureInput, "Geral avisa do campo de senha ativo")
        t.equal(LockPlan.refusal(adding: [.mouse], hasPermission: true, secureInput: true), nil, "Mouse pode com campo de senha ativo")

        t.equal(LockPlan.steps(active: [], adding: [.mouse]), [.exitShortcut, .mouse], "Mouse liga o atalho antes de bloquear")
        t.equal(LockPlan.steps(active: [], adding: LockMode.all.components), [.keyboard, .screen, .mouse], "Geral liga o atalho (no teclado) primeiro")
        t.equal(LockPlan.steps(active: [.keyboard], adding: [.mouse]), [.mouse], "Mouse sobre Teclado usa o atalho que já existe")
        t.equal(LockPlan.steps(active: [.screen], adding: [.mouse]), [.exitShortcut, .mouse], "Mouse sobre Tela exige o atalho")

        var started: [LockStep] = [], undone = 0
        let failed = LockPlan.run([.keyboard, .screen, .mouse], start: { started.append($0); return $0 != .screen }, undo: { undone += 1 })
        t.equal(failed, .screen, "diz qual parte falhou")
        t.equal(started, [.keyboard, .screen], "para na primeira falha")
        t.equal(undone, 1, "falha desfaz tudo")
        undone = 0
        t.equal(LockPlan.run([.keyboard], start: { _ in true }, undo: { undone += 1 }), nil, "tudo certo não tem falha")
        t.equal(undone, 0, "tudo certo não desfaz nada")
    }

    private static func exits(_ t: CheckRun) {
        for mode in LockMode.allCases {
            for limit in [true, false] {
                let text = LockPlan.exitText(mode.components, hasTimeLimit: limit)
                t.expect(text.contains("⌃⌥⌘Esc"), "\(mode.title): sempre mostra o atalho")
                t.equal(text.contains("espere"), limit, "\(mode.title): só fala em esperar com tempo (\(limit))")
                t.equal(text.contains("clique"), !mode.components.contains(.mouse), "\(mode.title): só manda clicar se o mouse funciona")
            }
            t.equal(LockPlan.offersButton(mode.components), !mode.components.contains(.mouse), "\(mode.title): botão só com mouse livre")
        }
    }

    private static func combo(_ t: CheckRun) {
        let all: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        t.expect(EmergencyCombo.matches(keyCode: 53, flags: all), "⌃⌥⌘Esc sai")
        t.expect(EmergencyCombo.matches(keyCode: 53, flags: all.union([.maskShift, .maskAlphaShift, .maskSecondaryFn])), "Shift, Caps Lock ou fn a mais não atrapalham")
        t.expect(!EmergencyCombo.matches(keyCode: 53, flags: [.maskAlternate, .maskCommand]), "⌥⌘Esc (forçar encerrar) não é o atalho")
        t.expect(!EmergencyCombo.matches(keyCode: 53, flags: []), "Esc sozinho não é o atalho")
        t.expect(!EmergencyCombo.matches(keyCode: 12, flags: all), "outra tecla não sai")
        t.expect(EmergencyCombo.matches(keyCode: UInt16(53), modifiers: [.control, .option, .command, .capsLock]), "vale também na tela preta")
        t.expect(!EmergencyCombo.matches(keyCode: UInt16(53), modifiers: [.shift]), "⇧Esc não é o atalho na tela preta")
    }
}
