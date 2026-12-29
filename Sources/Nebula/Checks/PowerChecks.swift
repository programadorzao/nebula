import Foundation

/// Checks for: manter acordado e agendamento. Run with `Nebula --check power`.
///
/// The generated scripts run here as the normal user, from a temp folder,
/// with stand-ins for pmset, caffeinate, launchctl and sudo.
enum PowerChecks {
    static func run(_ t: CheckRun) async {
        session(t)
        interruptions(t)
        battery(t)
        windows(t)
        conflicts(t)
        holidays(t)
        skips(t)
        storedData(t)
        generatedFiles(t)
        await renewal(t)
        await wake(t)
        await processes(t)
    }

    // MARK: - Helpers

    private static func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        CalendarDay.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// The owner's own rules.
    private static let ownerRules = [
        PowerScheduleRule(kind: .wakeOrPowerOn, days: Weekday.weekdays, minutes: 8 * 60 + 28),
        PowerScheduleRule(kind: .wakeOrPowerOn, days: Weekday.weekdays, minutes: 17 * 60 + 28),
    ]

    // MARK: - Session

    private static func session(_ t: CheckRun) {
        let start = at(2026, 12, 28, 10)
        let hour = AwakeSession.lasting(minutes: 60, from: start, screenMode: .allOn)!
        t.expect(!hour.isOver(at: start.addingTimeInterval(59 * 60)), "sessão de 1 h vale aos 59 min")
        t.expect(hour.isOver(at: start.addingTimeInterval(3600)), "sessão acaba na hora exata")
        t.expect(hour.isOver(at: start.addingTimeInterval(5 * 3600)), "Mac dormiu e acordou depois do fim: sessão já acabou")
        t.expect(hour.countdown(at: start.addingTimeInterval(5 * 3600)) == nil, "contagem com hora passada não forma intervalo")
        t.expect(hour.countdown(at: hour.endsAt!) == nil, "contagem no instante do fim não forma intervalo")
        t.equal(hour.countdown(at: start)?.upperBound, hour.endsAt, "contagem normal vai até o fim")
        t.equal(hour.choice, .minutes(60), "tempo escolhido fica guardado na sessão")

        let forever = AwakeSession.lasting(minutes: nil, from: start, screenMode: .allOn)!
        t.expect(!forever.isOver(at: .distantFuture), "sem limite nunca acaba sozinha")
        t.expect(AwakeSession.lasting(minutes: 0, from: start, screenMode: .allOn) == nil, "0 minuto não é sessão")
        t.expect(AwakeSession.lasting(minutes: -5, from: start, screenMode: .allOn) == nil, "minuto negativo não é sessão")
        t.equal(AwakeSession.lasting(minutes: .max, from: start, screenMode: .allOn)?.choice, .minutes(AwakeSession.maxMinutes), "minutos absurdos são limitados")
        t.expect(AwakeSession.until(start, from: start, screenMode: .allOn) == nil, "\"até\" uma hora passada não começa")

        t.equal(AwakeSession.nextOccurrence(hour: 22, minute: 0, after: start), at(2026, 12, 28, 22), "\"Até às\" 22:00 é hoje")
        t.equal(AwakeSession.nextOccurrence(hour: 7, minute: 0, after: start), at(2026, 12, 29, 7), "\"Até às\" 07:00 é amanhã")
        t.equal(AwakeSession.nextOccurrence(hour: 10, minute: 0, after: start), at(2026, 12, 29, 10), "\"Até às\" agora é amanhã")
        t.equal(AwakeSession.nextOccurrence(hour: 10, minute: 0, after: start.addingTimeInterval(20)), at(2026, 12, 29, 10), "\"Até às\" dentro do mesmo minuto é amanhã")

        t.equal(AwakeScreenMode.externalOnly.effective(externalScreenAvailable: false), .allOn, "sem segunda tela, vale Todas ligadas")
        t.expect(AwakeScreenMode.externalOnly.statusText(externalScreenAvailable: false).hasPrefix("Todas ligadas"), "e o topo diz isso")
        t.equal(AwakeScreenMode.externalOnly.effective(externalScreenAvailable: true), .externalOnly, "com segunda tela, vale Só a externa")
    }

    private static func interruptions(_ t: CheckRun) {
        // A Monday.
        let now = at(2026, 12, 28, 22)
        let rules = [PowerScheduleRule(kind: .sleepNow, days: Set(Weekday.allCases), minutes: 23 * 60)] + ownerRules
        let none = PowerSkipOptions()
        func until(_ date: Date) -> AwakeSession { AwakeSession.until(date, from: now, screenMode: .allOn)! }

        let hit = until(at(2026, 12, 29, 1)).interruption(rules: rules, skips: none, now: now)
        t.equal(hit?.date, at(2026, 12, 28, 23), "sessão até 01:00 passa pelo Dormir das 23:00")
        t.equal(hit?.kind, .sleepNow, "e o aviso é o de Dormir, não o de Ligar")
        t.expect(until(at(2026, 12, 28, 23)).interruption(rules: rules, skips: none, now: now) == nil, "sessão que acaba às 23:00 não passa por ele")
        t.expect(until(at(2026, 12, 29, 9)).interruption(rules: ownerRules, skips: none, now: now) == nil, "Ligar/Acordar não interrompe sessão")
        let skipped = PowerSkipOptions(skippedDays: [CalendarDay(year: 2026, month: 12, day: 28)])
        t.expect(until(at(2026, 12, 29, 1)).interruption(rules: rules, skips: skipped, now: now) == nil, "pulando o dia, o aviso some")
        let forever = AwakeSession.lasting(minutes: nil, from: now, screenMode: .allOn)!
        t.equal(forever.interruption(rules: rules, skips: skipped, now: now)?.date, at(2026, 12, 29, 23), "sem limite avisa do próximo Dormir")
        t.equal(AwakeSession.endBefore(at(2026, 12, 28, 23), now: now), at(2026, 12, 28, 22, 59), "\"Terminar antes\" acaba 1 min antes")
        t.expect(AwakeSession.endBefore(now.addingTimeInterval(30), now: now) == nil, "\"Terminar antes\" some quando não dá mais tempo")
    }

    private static func battery(_ t: CheckRun) {
        let rule = LowBatteryRule()
        t.equal(rule.percent, 20, "limite padrão de 20%")
        t.expect(rule.shouldStop(BatteryState(percent: 20, onBattery: true)), "para em 20% na bateria")
        t.expect(!rule.shouldStop(BatteryState(percent: 21, onBattery: true)), "não para em 21%")
        t.expect(!rule.shouldStop(BatteryState(percent: 5, onBattery: false)), "não para na tomada")
        t.expect(!LowBatteryRule(enabled: false).shouldStop(BatteryState(percent: 5, onBattery: true)), "não para se desligado")
        t.expect(!rule.shouldStop(nil), "não para em Mac sem bateria")
    }

    private static func windows(_ t: CheckRun) {
        let mac = CGRect(x: 0, y: 0, width: 1500, height: 900), other = CGRect(x: 1500, y: -200, width: 1920, height: 1080)
        let moved = BuiltInDisplay.relocated(CGRect(x: 300, y: 150, width: 900, height: 600), from: mac, to: other)
        t.expect(other.contains(moved) && moved.size == CGSize(width: 900, height: 600), "janela vai inteira para a outra tela, no mesmo tamanho")
        let small = CGRect(x: 1500, y: 0, width: 800, height: 600)
        t.expect(small.contains(BuiltInDisplay.relocated(mac, from: mac, to: small)), "janela maior que a outra tela é encolhida")
    }

    // MARK: - Rules

    private static func conflicts(_ t: CheckRun) {
        let nine = PowerScheduleRule(kind: .wakeOrPowerOn, days: Weekday.weekdays, minutes: 540)
        func count(_ other: PowerScheduleRule) -> Int { PowerRuleConflict.find(in: [nine, other]).count }

        t.equal(PowerRuleConflict.find(in: ownerRules).count, 0, "as regras do dono não conflitam")
        t.equal(count(PowerScheduleRule(kind: .shutdown, days: [.friday, .saturday], minutes: 540)), 1, "tipos diferentes no mesmo dia e minuto conflitam")
        t.equal(count(PowerScheduleRule(kind: .shutdown, days: Weekday.weekend, minutes: 540)), 0, "dias diferentes não conflitam")
        t.equal(count(PowerScheduleRule(kind: .shutdown, days: Weekday.weekdays, minutes: 541)), 0, "minutos diferentes não conflitam")
        t.equal(count(PowerScheduleRule(kind: .shutdown, enabled: false, days: Weekday.weekdays, minutes: 540)), 0, "regra desligada não conflita")
        t.equal(count(PowerScheduleRule(kind: .wakeOrPowerOn, days: Weekday.weekdays, minutes: 540)), 1, "regra repetida conflita")
        let message = PowerRuleConflict.find(in: [nine, PowerScheduleRule(kind: .shutdown, days: [.friday], minutes: 540)]).first?.message ?? ""
        t.expect(message.contains("Ligar/Acordar") && message.contains("Desligar") && message.contains("09:00") && message.contains("Sex"), "a mensagem diz quais regras, hora e dia")
    }

    private static func holidays(_ t: CheckRun) {
        t.equal(BrazilianHolidays.easter(2027).text, "2027-03-28", "Páscoa de 2027")
        t.equal(BrazilianHolidays.easter(2026).text, "2026-04-05", "Páscoa de 2026")
        t.equal(BrazilianHolidays.easter(2024).text, "2024-03-31", "Páscoa de 2024")
        t.equal(BrazilianHolidays.inYear(2027).map(\.day.text), [
            "2027-01-01", "2027-03-26", "2027-04-21", "2027-05-01", "2027-09-07",
            "2027-10-12", "2027-11-02", "2027-11-15", "2027-11-20", "2027-12-25",
        ], "os 10 feriados nacionais de 2027, sem Carnaval nem Corpus Christi")
    }

    private static func skips(_ t: CheckRun) {
        let monday = CalendarDay(year: 2026, month: 12, day: 28)
        let pause = PowerSkipOptions(pausedUntil: CalendarDay(year: 2027, month: 1, day: 3))
        t.equal(pause.dates(from: monday).map(\.text),
                ["2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02", "2027-01-03"], "pausa inclui hoje e o último dia")
        t.equal(SharedStore.upcomingEvents(from: ownerRules, skipping: pause, after: at(2026, 12, 28, 7)).first?.date,
                at(2027, 1, 4, 8, 28), "depois da pausa, volta na segunda às 08:28")
        t.equal(pause.current(on: CalendarDay(year: 2027, month: 1, day: 4)), PowerSkipOptions(), "pausa vencida não conta como mudança")

        let holidays = PowerSkipOptions(skipHolidays: true)
        t.equal(SharedStore.upcomingEvents(from: ownerRules, skipping: holidays, after: at(2026, 12, 31, 18)).first?.date,
                at(2027, 1, 4, 8, 28), "pula 1º de janeiro (sexta)")
        let dates = holidays.dates(from: monday)
        t.expect(dates.contains(CalendarDay(year: 2027, month: 3, day: 26)) && dates.contains(CalendarDay(year: 2027, month: 12, day: 25)), "as datas gravadas cobrem 400 dias")
        t.expect(dates.allSatisfy(holidays.skipsAll), "datas gravadas e regra do app dizem a mesma coisa")
        t.equal(PowerSkipOptions(skippedDays: [monday.adding(days: -1), monday]).dates(from: monday), [monday], "dia pulado que já passou não é gravado")

        let long = PowerSkipOptions(pausedUntil: monday.adding(days: 90))
        t.equal(SharedStore.upcomingEvents(from: ownerRules, skipping: long, after: at(2026, 12, 28, 7)).first.map { CalendarDay($0.date) },
                CalendarDay(year: 2027, month: 3, day: 29), "pausa longa ainda acha o próximo evento")
        t.equal(SharedStore.upcomingEvents(from: ownerRules, after: at(2026, 12, 28, 9), count: 3).map(\.date),
                [at(2026, 12, 28, 17, 28), at(2026, 12, 29, 8, 28), at(2026, 12, 29, 17, 28)], "próximos três eventos, em ordem")
    }

    /// What installed versions already have on disk.
    private static func storedData(_ t: CheckRun) {
        let old = #"[{"id":"7C0E2F6E-5B0B-4C39-9C93-0D6C7C1C5B11","kind":"wakeOrPowerOn","enabled":true,"days":[4,0,2,1,3],"minutes":508}]"#
        let rules = (try? JSONDecoder().decode([PowerScheduleRule].self, from: Data(old.utf8))) ?? []
        t.equal(rules.first?.minutes, 508, "regras salvas pela versão anterior continuam abrindo")
        t.equal(rules.first?.days, Weekday.weekdays, "com os mesmos dias")
        t.equal(PowerScheduleManager.signature(rules), PowerScheduleManager.signature([ownerRules[0]]), "e são reconhecidas como a mesma regra")

        let full = PowerSkipOptions(pausedUntil: .today, skipHolidays: true, skippedDays: [.today], coveredUntil: .today)
        let copy = (try? JSONEncoder().encode(full)).flatMap { try? JSONDecoder().decode(PowerSkipOptions.self, from: $0) }
        t.equal(copy, full, "pausas e feriados gravam e abrem iguais")
    }

    // MARK: - What gets installed

    private static func generatedFiles(_ t: CheckRun) {
        t.equal(PowerScripts.rulesFile(ownerRules), "wakeorpoweron 08:28 MTWRF\nwakeorpoweron 17:28 MTWRF\n", "arquivo de regras")
        t.equal(PowerScripts.rulesFile([PowerScheduleRule(kind: .sleepNow, days: [.sunday, .thursday, .saturday], minutes: 5)]), "sleep 00:05 RSU\n", "letras dos dias e hora com zeros")
        t.equal(PowerScripts.rulesFile([PowerScheduleRule(minutes: 99_999), PowerScheduleRule(enabled: false), PowerScheduleRule(days: [])]), "", "regra inválida, desligada ou sem dia não é gravada")
        t.equal(Weekday.allCases.map(\.pmsetLetter).joined(), "MTWRFSU", "letras na ordem que o script usa")
        t.equal(Weekday.allCases.map(\.launchdNumber), [1, 2, 3, 4, 5, 6, 0], "dias do launchd: domingo é 0")
        t.equal((1...7).map { Weekday(calendarWeekday: $0) }, [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday], "dias do Calendar")

        let monday = CalendarDay(year: 2026, month: 12, day: 28)
        let file = PowerScripts.skipsFile(PowerSkipOptions(skippedDays: [monday, monday.adding(days: 4)]), today: monday)
        t.equal(file, "2026-12-28\n2027-01-01\n", "arquivo de dias pulados")
        t.expect(PowerScripts.wakePlist(for: [PowerScheduleRule(kind: .sleepNow)]) == nil, "sem regra de Ligar não há serviço de acordar")

        let install = PowerScripts.installCommand(rules: ownerRules, skips: PowerSkipOptions(skipHolidays: true), today: monday, cancelRepeating: true)
        let removal = PowerScripts.installCommand(rules: [], skips: PowerSkipOptions(), today: monday, cancelRepeating: false)
        for (name, command) in [("instalar", install), ("remover", removal)] {
            t.expect(!command.contains("\"") && !command.contains("\\") && !command.contains("\n"), "comando de \(name) cabe no texto do AppleScript")
            t.equal(ShellRunner.run("/bin/sh", ["-n", "-c", command]).exitCode, 0, "comando de \(name) sem erro de sintaxe")
        }
        t.expect(install.contains(Data(PowerScripts.rulesFile(ownerRules).utf8).base64EncodedString()), "o comando leva o arquivo de regras")
        t.expect(removal.contains("rm -rf /Library/Nebula") && !install.contains("rm -rf"), "só a remoção apaga a pasta")
    }

    private static func write(_ text: String, _ url: URL, executable: Bool = false) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }

    /// Runs the real renewal script against a pretend pmset that keeps its
    /// events in a text file, and compares with what the app itself expects.
    private static func renewal(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let events = dir.appendingPathComponent("events")
            let pmset = dir.appendingPathComponent("pmset")
            try write(#"""
            #!/bin/bash
            EVENTS='\#(events.path)'
            if [ "$1" = -g ]; then echo "Scheduled power events:"; cat "$EVENTS"; exit 0; fi
            shift
            if [ "$1" = cancel ]; then
              shift; full="${2:0:6}20${2:6}"
              grep -vF " $1 at $full by '$3'" "$EVENTS" > "$EVENTS.tmp"; mv "$EVENTS.tmp" "$EVENTS"
            else
              echo " [0]  $1 at ${2:0:6}20${2:6} by '$3'" >> "$EVENTS"
            fi
            """#, pmset, executable: true)

            let paths = PowerScripts.Paths(dir: dir.path, pmset: pmset.path)
            let script = dir.appendingPathComponent("power-renew.sh")
            try write(PowerScripts.renewScript(paths), script)
            t.equal(ShellRunner.run("/bin/bash", ["-n", script.path]).exitCode, 0, "script de renovação sem erro de sintaxe")

            let rules = ownerRules + [PowerScheduleRule(kind: .shutdown, days: Set(Weekday.allCases), minutes: 23 * 60 + 50)]
            let today = CalendarDay.today
            let skips = PowerSkipOptions(pausedUntil: today.adding(days: 2), skipHolidays: true, skippedDays: [today.adding(days: 6)])
            try write(PowerScripts.rulesFile(rules), dir.appendingPathComponent("power-rules.txt"))
            try write(PowerScripts.skipsFile(skips, today: today), dir.appendingPathComponent("power-skips.txt"))
            let foreign = " [1]  wakeorpoweron at 01/01/2030 10:00:00 by 'com.outro.app'\n"
            try write(foreign + " [2]  wakepoweron at 01/02/2030 10:00:00 by 'local.nebula'\n".replacingOccurrences(of: "wakepoweron", with: "wakeorpoweron"), events)

            func nebula() -> [String] {
                PowerScheduleManager.parse(ShellRunner.run(pmset.path, ["-g", "sched"]).output)
                    .filter(\.isNebula).compactMap { e in e.date.map { "\($0.timeIntervalSince1970) \(e.rawKind)" } }.sorted()
            }
            let last = today.adding(days: PowerScripts.eventHorizon)
            let expected = SharedStore.upcomingEvents(from: rules, skipping: skips, count: 500)
                .filter { CalendarDay($0.date) <= last }
                .map { "\($0.date.timeIntervalSince1970) \($0.kind.pmsetKeyword)" }.sorted()

            ShellRunner.run("/bin/bash", [script.path])
            t.equal(nebula(), expected, "script cria exatamente os eventos que o app espera (\(expected.count))")
            t.expect((try? String(contentsOf: events, encoding: .utf8))?.contains("com.outro.app") == true, "evento de outro app fica")

            ShellRunner.run("/bin/bash", [script.path])
            t.equal(nebula(), expected, "rodar de novo não repete eventos")

            try write("", dir.appendingPathComponent("power-rules.txt"))
            ShellRunner.run("/bin/bash", [script.path, "auto"])
            t.equal(nebula(), expected, "carga do serviço logo depois de Salvar não faz nada")
            let stamp = dir.appendingPathComponent("last-renew").path
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: stamp)
            ShellRunner.run("/bin/bash", [script.path, "auto"])
            t.equal(nebula(), [], "ao ligar o Mac, renova de verdade (sem regras, sem eventos)")
        }
    }

    private static func wake(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let log = dir.appendingPathComponent("log")
            /// Logs its own name and arguments, then does `then`.
            func fake(_ name: String, then: String) throws -> String {
                let url = dir.appendingPathComponent(name)
                try write("#!/bin/bash\necho \"\(name) $*\" >> '\(log.path)'\n\(then)\n", url, executable: true)
                return url.path
            }
            var paths = PowerScripts.Paths(dir: dir.path, daemons: dir.path)
            paths.launchctl = try fake("launchctl", then: "shift 2; exec \"$@\"")
            paths.sudo = try fake("sudo", then: "shift 3; exec \"$@\"")
            paths.caffeinate = try fake("caffeinate", then: "exit 0")

            func run(consoleUser: String) throws -> [String] {
                try? FileManager.default.removeItem(at: log)
                try write(consoleUser, dir.appendingPathComponent("console"))
                paths.consoleUser = "/bin/cat '\(dir.path)/console'"
                let script = dir.appendingPathComponent("power-wake.sh")
                try write(PowerScripts.wakeScript(paths), script)
                if consoleUser == "root" { t.equal(ShellRunner.run("/bin/bash", ["-n", script.path]).exitCode, 0, "script de acordar sem erro de sintaxe") }
                ShellRunner.run("/bin/bash", [script.path])
                return ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            }

            let me = NSUserName(), stay = "-u -d -i -t 900"
            let asUser = ["launchctl asuser \(getuid()) \(paths.sudo) -n -u \(me) \(paths.caffeinate) \(stay)",
                          "sudo -n -u \(me) \(paths.caffeinate) \(stay)", "caffeinate \(stay)"]
            t.equal(try run(consoleUser: "root"), ["caffeinate \(stay)"], "na tela de login, roda direto")
            t.equal(try run(consoleUser: me), asUser, "com alguém logado, roda como essa pessoa")
            t.equal(try run(consoleUser: "a; touch '\(dir.path)/pwned'"), ["caffeinate \(stay)"], "nome estranho não é usado")
            t.expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("pwned").path), "nem executado")

            paths.caffeinate = try fake("caffeinate", then: "kill -TERM $$; sleep 1")
            t.equal(try run(consoleUser: me), asUser, "Encerrar no app não faz começar de novo")
            paths.caffeinate = try fake("caffeinate", then: "exit 0")
            paths.sudo = try fake("sudo", then: "exit 1")
            t.equal(try run(consoleUser: me).last, "caffeinate \(stay)", "se não der para rodar como a pessoa, fica acordado assim mesmo")

            try write(CalendarDay.today.text + "\n", dir.appendingPathComponent("power-skips.txt"))
            t.equal(try run(consoleUser: me), [], "em dia pulado, não faz nada")

            let system = PowerScripts.Paths.system
            for (name, text) in [("renovação", PowerScripts.renewPlist(system)), ("acordar", PowerScripts.wakePlist(for: ownerRules, system) ?? "")] {
                let url = dir.appendingPathComponent("x.plist")
                try write(text, url)
                t.equal(ShellRunner.run("/usr/bin/plutil", ["-lint", url.path]).exitCode, 0, "plist de \(name) é válido")
                let plist = NSDictionary(contentsOf: url)
                if name == "acordar" {
                    t.equal((plist?["StartCalendarInterval"] as? [[String: Int]])?.count, 10, "um horário por dia e regra")
                } else {
                    t.equal(plist?["RunAtLoad"] as? Bool, true, "renova também quando o Mac liga")
                }
            }

            // Compiled, never run: proves the quoting survives AppleScript.
            let command = PowerScripts.installCommand(rules: ownerRules, skips: PowerSkipOptions(skipHolidays: true), today: .today, cancelRepeating: false)
            let compiled = ShellRunner.run("/usr/bin/osacompile", ["-o", dir.appendingPathComponent("x.scpt").path, "-e", "do shell script \"\(command)\" with administrator privileges"])
            t.equal(compiled.exitCode, 0, "o pedido de senha é um AppleScript válido")
        }
    }

    /// Finding and ending only the exact process, tried on a harmless `sleep`.
    private static func processes(_ t: CheckRun) async {
        t.equal(PowerScripts.stayAwakeCommand(), ["/usr/bin/caffeinate", "-u", "-d", "-i", "-t", "900"], "comando dos 15 minutos")
        let raw: [UInt8] = [2, 0, 0, 0] + Array("/bin/x".utf8) + [0, 0, 0] + Array("x".utf8) + [0] + Array("-a b".utf8) + [0] + Array("PATH=1".utf8) + [0]
        t.equal(ScheduledWakeFinder.parseArguments(raw), ["x", "-a b"], "leitura dos argumentos de um processo")
        t.expect(ScheduledWakeFinder.parseArguments([9, 0, 0, 0, 47]) == nil, "leitura incompleta não vale")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["97.531"]
        guard (try? process.run()) != nil else { return t.expect(false, "abrir o processo de teste") }
        defer { if process.isRunning { process.terminate() } }
        try? await Task.sleep(for: .milliseconds(200))

        let command = ["/bin/sleep", "97.531"]
        let found = ScheduledWakeFinder.processes(running: command)
        t.equal(found.map(\.pid), [process.processIdentifier], "acha só o processo com os argumentos exatos")
        t.expect(ScheduledWakeFinder.processes(running: ["/bin/sleep", "97.53"]).isEmpty, "argumento parecido não serve")
        guard let start = found.first?.startedAt else { return }
        t.expect(abs(start.timeIntervalSinceNow) < 5, "hora de início certa")
        t.expect(!ScheduledWakeFinder.terminate(pid: process.processIdentifier, startedAt: start.addingTimeInterval(-60), running: command), "número reaproveitado por outro processo não é encerrado")
        t.expect(ScheduledWakeFinder.terminate(pid: process.processIdentifier, startedAt: start, running: command), "encerra o processo certo")
        process.waitUntilExit()
        t.expect(process.terminationReason == .uncaughtSignal, "e ele acabou mesmo")
    }
}

private extension PowerSkipOptions {
    func skipsAll(_ day: CalendarDay) -> Bool { skips(day) }
}
