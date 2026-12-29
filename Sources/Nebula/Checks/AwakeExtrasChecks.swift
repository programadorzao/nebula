import Foundation

/// Checks for: acordado até terminar e tampa mágica. Run with `Nebula --check awakeextras`.
///
/// Never touches a screen, sleep or notifications. The only processes used
/// are `sleep`s started here.
enum AwakeExtrasChecks {
    static func run(_ t: CheckRun) async {
        session(t)
        after(t)
        wording(t)
        picking(t)
        naming(t)
        secrets(t)
        lid(t)
        await sensor(t)
        await watching(t)
    }

    private static let start = Date(timeIntervalSince1970: 1_798_000_000)
    private static let ffmpeg = WatchedProcess(pid: 100, startedAt: start, name: "ffmpeg", isApp: false)

    // MARK: - Session

    private static func session(_ t: CheckRun) {
        let open = AwakeSession.waiting(for: ffmpeg, maxMinutes: nil, from: start, screenMode: .allOn)!
        t.expect(open.endsAt == nil, "esperar sem máximo não tem hora de término")
        t.equal(open.label, "até o ffmpeg terminar", "o rótulo diz o que se espera")
        t.equal(open.choice, .process, "nenhum tempo pronto fica marcado")
        t.expect(open.ending(at: .distantFuture, processRunning: true) == nil, "enquanto roda, não acaba")
        t.equal(open.ending(at: start, processRunning: false), .processEnded, "acaba quando o processo acaba")

        let capped = AwakeSession.waiting(for: ffmpeg, maxMinutes: 240, from: start, screenMode: .allOn)!
        let end = start.addingTimeInterval(4 * 3600)
        t.equal(capped.endsAt, end, "no máximo 4 h")
        t.expect(capped.ending(at: end.addingTimeInterval(-1), processRunning: true) == nil, "antes do máximo, continua")
        t.equal(capped.ending(at: end, processRunning: true), .timeUp, "no máximo, acaba mesmo rodando")
        t.equal(capped.ending(at: end.addingTimeInterval(3600), processRunning: false), .processEnded, "Mac dormiu e os dois passaram: conta como terminado")
        t.expect(AwakeSession.waiting(for: ffmpeg, maxMinutes: 0, from: start, screenMode: .allOn) == nil, "máximo de 0 não é sessão")

        let timed = AwakeSession.lasting(minutes: 60, from: start, screenMode: .allOn)!
        t.expect(timed.ending(at: start, processRunning: false) == nil, "sessão comum não liga para processos")
        t.equal(timed.ending(at: start.addingTimeInterval(3600), processRunning: true), .timeUp, "e acaba no relógio")
    }

    private static func after(_ t: CheckRun) {
        for choice in AwakeAfter.allCases {
            t.equal(choice.action(after: .processEnded), choice, "terminou: \"\(choice.title)\" é feito")
            t.equal(choice.action(after: .timeUp), .nothing, "só o tempo máximo acabou: \"\(choice.title)\" não é feito")
        }
        let end = start.addingTimeInterval(SleepCountdown.seconds)
        t.equal(SleepCountdown.seconds, 60, "contagem de 60 segundos antes de dormir")
        t.equal(SleepCountdown.step(sleepsAt: end, now: start.addingTimeInterval(59)), .wait, "aos 59 s ainda espera")
        t.equal(SleepCountdown.step(sleepsAt: end, now: end.addingTimeInterval(0.4)), .sleep, "no fim, dorme")
        t.equal(SleepCountdown.step(sleepsAt: end, now: end.addingTimeInterval(3600)), .missed, "Mac dormiu no meio da contagem: não dorme de novo ao acordar")
    }

    private static func wording(_ t: CheckRun) {
        let cases: [(TimeInterval, String)] = [
            (-5, "0 s"), (40, "40 s"), (60, "1 min"), (12 * 60 + 30, "12 min"), (3600, "1 h"),
            (3900, "1 h 05 min"), (86400, "1 dia"), (3 * 86400 + 2 * 3600, "3 dias e 2 h"),
        ]
        for (seconds, text) in cases { t.equal(WatchedProcess.durationText(seconds), text, "duração \(text)") }
        t.expect(ffmpeg.notice(for: .processEnded, at: start.addingTimeInterval(3900)).contains("terminou, depois de 1 h 05 min"), "o aviso diz quanto durou")
        t.expect(ffmpeg.notice(for: .timeUp, at: start).contains("ainda não terminou"), "o aviso do tempo máximo diz que não terminou")
        let xcode = WatchedProcess(pid: 1, startedAt: start, name: "Xcode", isApp: true)
        t.equal(xcode.label, "até o Xcode fechar", "app fecha, comando termina")
    }

    // MARK: - Processes

    private static func process(_ path: String, _ arguments: [String], pid: pid_t = 50, parent: pid_t = 1, age: TimeInterval = 0, folder: String? = nil) -> RunningProcess {
        RunningProcess(pid: pid, parent: parent, startedAt: start.addingTimeInterval(-age), path: path, arguments: arguments, folder: folder)
    }

    private static func picking(_ t: CheckRun) {
        func works(_ path: String, _ arguments: [String]) -> Bool { WaitCandidates.isWork(process(path, arguments)) }
        t.expect(works("/opt/homebrew/bin/ffmpeg", ["ffmpeg", "-i", "a.mov"]), "ffmpeg entra")
        t.expect(works("/usr/bin/rsync", ["rsync", "-a", "a", "b"]), "rsync entra")
        t.expect(works("/bin/bash", ["bash", "backup.sh"]), "script de shell entra")
        t.expect(works("/bin/bash", ["bash", "-e", "backup.sh"]), "também com opções antes")
        t.expect(!works("/bin/zsh", ["-zsh"]), "terminal parado não entra")
        t.expect(!works("/bin/zsh", ["zsh", "-c", "algo"]), "shell com código solto não entra")
        t.expect(!works("/opt/homebrew/bin/node", ["node"]), "node sem script não entra")
        t.expect(!works("/usr/libexec/rapportd", ["/usr/libexec/rapportd"]), "serviço do sistema não entra")
        t.expect(!works("/Users/a/.vscode/extensions/x/jre/bin/java", ["java", "-jar", "x.jar"]), "ajudante do editor não entra")
        t.expect(!works("/usr/bin/git", ["git", "fsmonitor--daemon", "start"]), "git de plantão não entra")
        t.expect(works("/usr/local/bin/docker", ["docker", "build", "."]), "docker build entra")
        t.expect(!works("/usr/local/bin/docker", ["docker", "ps"]), "docker ps não entra")

        let list = [
            process("/opt/homebrew/bin/node", ["npm run build", "", ""], pid: 10, age: 60, folder: "/Users/a/site"),
            process("/bin/sh", ["sh", "-c", "vite build"], pid: 11, parent: 10, age: 59),
            process("/opt/homebrew/bin/node", ["node", "/Users/a/site/node_modules/.bin/vite", "build"], pid: 12, parent: 11, age: 58),
            process("/bin/bash", ["bash", "converter.sh"], pid: 20, age: 30),
            process("/opt/homebrew/bin/ffmpeg", ["ffmpeg", "-i", "/Users/a/filme.mov", "b.mp4"], pid: 21, parent: 20, age: 10),
        ]
        let found = WaitCandidates.commands(from: list, home: "/Users/a")
        t.equal(found.map(\.process.pid), [21, 20, 10], "do mais novo ao mais antigo, sem as etapas internas do npm")
        t.equal(found.last?.folder, "~/site", "pasta com ~")
        t.expect(found.last?.matches("npm SITE") == true && found.last?.matches("ffmpeg") == false, "a busca olha nome e pasta")
        t.equal(found.first?.description(at: start), "filme.mov · há 10 s", "descrição com o arquivo e o tempo")
    }

    private static func naming(_ t: CheckRun) {
        func name(_ path: String, _ arguments: [String]) -> String {
            let (name, detail) = WaitCandidates.describe(process(path, arguments))
            return [name, detail].compactMap { $0 }.joined(separator: " | ")
        }
        let cases: [(String, [String], String)] = [
            ("/x/usr/bin/swift-package", ["/x/usr/bin/swift-build", "-c", "release"], "swift build"),
            ("/x/usr/bin/swift-package", ["/x/usr/bin/swift-test"], "swift test"),
            ("/x/usr/bin/xcodebuild", ["xcodebuild", "-scheme", "Loja", "build"], "xcodebuild | Loja"),
            ("/opt/homebrew/bin/node", ["npm run build", ""], "npm run build"),
            ("/opt/homebrew/bin/node", ["node", "/a/npm/bin/npm-cli.js", "install"], "npm install"),
            ("/opt/homebrew/bin/node", ["node", "-r", "dotenv", "src/server.js"], "node server.js"),
            ("/y/Python.app/Contents/MacOS/Python", ["python3", "-u", "/Users/a/treino.py", "--epochs", "3"], "python treino.py"),
            ("/y/bin/python3.13", ["python3.13", "-m", "http.server"], "python http.server"),
            ("/bin/bash", ["/bin/bash", "-pu", "/opt/homebrew/Library/Homebrew/brew.sh", "install", "wget"], "brew install"),
            ("/usr/bin/git", ["git", "clone", "https://site.com/a.git"], "git clone"),
            ("/usr/bin/git", ["git", "-C", "/segredo", "push"], "git"),
            ("/usr/bin/curl", ["curl", "-O", "https://site.com/baixar/x.zip?id=1"], "curl | site.com"),
            ("/z/bin/java", ["java", "-cp", "/a/gradle-wrapper.jar", "org.gradle.wrapper.GradleWrapperMain", "assembleDebug"], "gradle assembleDebug"),
            ("/opt/homebrew/bin/ffmpeg", ["ffmpeg", "-i", "rtmp://site.com/live/abc", "a.mp4"], "ffmpeg"),
        ]
        for (path, arguments, expected) in cases { t.equal(name(path, arguments), expected, "nome: \(expected)") }
    }

    private static func secrets(_ t: CheckRun) {
        let secret = "hunter2"
        let lines: [[String]] = [
            ["curl", "-H", "Authorization: Bearer \(secret)", "https://site.com"],
            ["curl", "-u", "eu:\(secret)", "https://site.com"],
            ["curl", "https://eu:\(secret)@site.com/x"],
            ["curl", "https://site.com/x?token=\(secret)"],
            ["npm", "--token", secret, "publish"],
            ["npm", "publish", "--otp-secret=\(secret)"],
            ["docker", "run", "-e", "API_KEY=\(secret)", "imagem"],
            ["docker", "login", "--password", secret],
            ["git", "clone", "https://\(secret)@github.com/a/b"],
            ["ffmpeg", "-i", "https://site.com/\(secret)/a.m3u8", "b.mp4"],
            ["rsync", "-a", "eu@site:\(secret)", "."],
            ["python3", "script.py", "--password", secret],
            ["python3", "-c", "senha='\(secret)'"],
            ["make", "deploy", "PASSWORD=\(secret)"],
        ]
        for line in lines {
            let candidate = process("/usr/bin/\(line[0])", line, folder: "/Users/a/projeto")
            let (name, detail) = WaitCandidates.describe(candidate)
            t.expect(!"\(name) \(detail ?? "")".contains(secret), "segredo não aparece: \(line[0]) \(line[1])")
        }
        let flagged = WaitCandidates.describe(process("/usr/bin/npm", ["npm", "publish", "--token", secret]))
        t.equal(flagged.name, "npm", "com um segredo na linha, só o programa aparece")
        t.equal(WaitCandidates.describe(process("/usr/bin/npm", ["npm", "a1b2c3d4e5f6a7b8c9d0e1f2"])).name, "npm", "código comprido não vira nome")
    }

    // MARK: - Lid

    private static func lid(_ t: CheckRun) {
        func after(_ angles: [Int?], from lid: MagicLid = MagicLid()) -> MagicLid {
            var lid = lid
            angles.forEach { lid.read($0) }
            return lid
        }
        t.equal(MagicLid().threshold, 60, "limite padrão de 60 graus")
        t.equal(MagicLid(threshold: 500).threshold, 90, "limite salvo absurdo é corrigido")
        t.equal(after([104, 104]).state, .on, "tampa aberta: tela ligada")
        t.equal(after([50, 50]).state, .on, "duas leituras baixas ainda não apagam")
        let dark = after([50, 50, 50])
        t.equal(dark.state, .dark, "três seguidas apagam")
        t.equal(after([50, 50, 70, 50, 50]).state, .on, "uma leitura alta no meio recomeça a conta")
        t.equal(after([60, 60, 60, 60]).state, .on, "bem no limite não apaga")
        t.equal(after([4, 3, 0, 0, 0]).state, .on, "tampa fechada não conta: o macOS cuida dela")
        t.equal(after([61, 59, 62, 60, 66, 59, 67, 67, 67], from: dark).state, .dark, "tremer em volta do limite não acende")
        t.equal(after([68], from: dark).state, .dark, "uma leitura alta só não acende")
        t.equal(after([68, 70], from: dark).state, .on, "levantar traz a tela de volta")

        var kept = dark
        kept.keepOn()
        t.equal(kept.state, .keptOn, "dois cliques ou Esc trazem a tela")
        t.equal(after(Array(repeating: 40, count: 50), from: kept).state, .keptOn, "e ela fica, com a tampa baixa")
        t.equal(after([90, 90, 40, 40, 40], from: kept).state, .dark, "levantar e abaixar de novo volta a apagar")
        var lost = kept
        lost.screenLost()
        t.equal(after([40, 40, 40], from: lost).state, .keptOn, "e continua valendo se a segunda tela sumir e voltar")

        lost = dark
        lost.screenLost()
        t.equal(lost.state, .on, "sem segunda tela, a tela do Mac volta")
        t.equal(after(Array(repeating: nil, count: 7), from: dark).state, .dark, "falhas curtas do sensor não piscam")
        t.equal(after(Array(repeating: nil, count: 8), from: dark).state, .on, "sensor mudo por 2 s: a tela volta")
        t.expect(after(Array(repeating: nil, count: 99)).isBlind && !after([nil, 90]).isBlind, "e só então o sensor é reaberto")

        var moved = after([70, 70])
        moved.setThreshold(80)
        t.equal(after(Array(repeating: 70, count: 9), from: moved).state, .keptOn, "mexer no limite não apaga a tela na hora")
        t.equal(after([100, 100, 70, 70, 70], from: moved).state, .dark, "só depois de levantar e abaixar")
        moved = dark
        moved.setThreshold(40)
        t.equal(after([50, 50], from: moved).state, .on, "baixar o limite acende se a tampa já passou dele")
    }

    private static func sensor(_ t: CheckRun) async {
        t.equal(LidAngleSensor.angle(fromReport: [1, 104, 0]), 104, "leitura de 104 graus")
        t.equal(LidAngleSensor.angle(fromReport: [1, 0x04, 0x01]), 260, "dois bytes, o menor primeiro")
        t.expect(LidAngleSensor.angle(fromReport: [1, 0xFF, 0xFF]) == nil, "ângulo impossível não vale")
        t.expect(LidAngleSensor.angle(fromReport: [2, 104, 0]) == nil, "outro relatório não vale")
        t.expect(LidAngleSensor.angle(fromReport: [1, 104]) == nil, "resposta curta não vale")
        t.expect(LidAngleSensor.isLidSensor(vendor: 0x05AC, product: 0x8104, usagePage: 0x20, usage: 0x8A), "aceita o sensor da tampa")
        t.expect(!LidAngleSensor.isLidSensor(vendor: 0x05AC, product: 0x8104, usagePage: 0x01, usage: 0x06), "nunca um teclado")
        t.expect(!LidAngleSensor.isLidSensor(vendor: nil, product: nil, usagePage: 0x20, usage: 0x8A), "nem um aparelho sem identificação")

        // Read-only. A Mac without the sensor passes too.
        let (state, angle) = await MainActor.run {
            let sensor = LidAngleSensor()
            defer { sensor.close() }
            return (sensor.open(), sensor.angle())
        }
        t.expect((state == .available) == (angle != nil), "sensor deste Mac: \(state), \(angle.map { "\($0) graus" } ?? "sem leitura")")
    }

    // MARK: - Watching a real process

    private static func watching(_ t: CheckRun) async {
        func sleep(_ seconds: String) -> (Process, WatchedProcess)? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = [seconds]
            process.environment = ["NEBULA_CHECK_TOKEN": "nao-mostrar"]
            guard (try? process.run()) != nil, let date = ProcessTable.startDate(of: process.processIdentifier) else { return nil }
            return (process, WatchedProcess(pid: process.processIdentifier, startedAt: date, name: "sleep", isApp: false))
        }
        /// Seconds until the watcher says it ended, or nil if it doesn't.
        func wait(_ process: WatchedProcess, upTo limit: TimeInterval) async -> TimeInterval? {
            let began = Date()
            let watcher = await ProcessWatcher()
            let flag = Flag()
            await watcher.watch(process) { flag.count += 1 }
            while flag.count == 0, Date().timeIntervalSince(began) < limit { try? await Task.sleep(for: .milliseconds(20)) }
            try? await Task.sleep(for: .milliseconds(100))
            await watcher.stop()
            return flag.count == 1 ? Date().timeIntervalSince(began) : nil
        }

        guard let (short, target) = sleep("0.8") else { return t.expect(false, "abrir o processo de teste") }
        t.expect(ProcessTable.isRunning(target), "o processo certo está rodando")
        let reused = WatchedProcess(pid: target.pid, startedAt: target.startedAt.addingTimeInterval(-60), name: "sleep", isApp: false)
        t.expect(!ProcessTable.isRunning(reused), "mesmo número com outro início é outro processo")
        let mine = ProcessTable.all().first { $0.pid == target.pid }
        t.equal(mine?.arguments, ["/bin/sleep", "0.8"], "lê só os argumentos, nunca o ambiente")
        t.expect(mine?.folder != nil, "e a pasta")
        t.expect(await wait(reused, upTo: 0.5) != nil, "número reaproveitado: avisa logo que já acabou")
        t.expect(await wait(target, upTo: 5) != nil, "avisa uma vez quando o processo acaba")
        short.waitUntilExit()
        t.expect(!ProcessTable.isRunning(target), "depois disso ele não conta como rodando")
        t.expect(await wait(target, upTo: 2) != nil, "esperar por algo que já acabou avisa logo")

        guard let (long, other) = sleep("30") else { return t.expect(false, "abrir o segundo processo de teste") }
        defer { long.terminate() }
        t.expect(await wait(other, upTo: 0.6) == nil, "enquanto roda, não avisa")
    }

    private final class Flag: @unchecked Sendable { var count = 0 }
}
