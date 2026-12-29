import Foundation

/// Checks for: Áudio. Only reads the real devices; never changes the sound.
enum AudioChecks {
    static func run(_ t: CheckRun) async {
        firstOrder(t)
        targets(t)
        editing(t)
        patience(t)
        widgets(t)
        hardware(t)
    }

    private static func device(_ uid: String, _ kind: AudioKind) -> AudioDevice { AudioDevice(uid: uid, name: uid.capitalized, kind: kind) }
    private static let mac = device("mac", .builtIn), usb = device("usb", .usb), headset = device("fone", .bluetooth)
    private static let teams = device("teams", .virtual), phone = device("iphone", .phone)

    private static func pin(_ devices: [AudioDevice], current: String? = nil, side: AudioSide = .mic, on: Bool = true) -> AudioPin {
        var pin = AudioPin()
        pin.isOn = on
        pin.meet(devices, current: current, side: side)
        return pin
    }

    private static func firstOrder(_ t: CheckRun) {
        t.equal(pin([teams, headset, mac], current: "fone").list.map(\.uid), ["mac", "fone", "teams"], "microfone do fone não começa em primeiro, mesmo em uso")
        t.equal(pin([mac, usb], current: "usb").list.map(\.uid), ["usb", "mac"], "o microfone que já estava em uso começa em primeiro")
        t.equal(pin([mac, headset], current: "fone", side: .output).list.map(\.uid), ["fone", "mac"], "na saída, o fone em uso começa em primeiro")
        t.equal(pin([teams, mac], current: "teams").list.map(\.uid), ["mac", "teams"], "virtual não começa em primeiro")

        var known = pin([mac, teams])
        known.meet([mac, teams, headset], current: "fone", side: .mic)
        t.equal(known.list.map(\.uid), ["mac", "fone", "teams"], "aparelho novo entra no fim, antes dos virtuais")
        var renamed = mac
        renamed.name = "Outro nome"
        known.meet([renamed], current: nil, side: .mic)
        t.equal(known.list.first?.name, "Outro nome", "nome novo é atualizado")
        t.equal(known.list.count, 3, "quem desconecta continua na lista")
    }

    private static func targets(_ t: CheckRun) {
        let all = [mac, headset, teams]
        let fixed = pin(all)
        t.equal(fixed.target(in: all), "mac", "fone conectou: continua no do Mac")
        t.equal(fixed.target(in: [headset, teams]), "fone", "sem o do Mac (tampa fechada): plano B")
        t.equal(fixed.target(in: [teams]), nil, "virtual nunca é plano B: o macOS decide")
        t.equal(fixed.target(in: []), nil, "sem aparelho nenhum não escolhe")
        t.equal(fixed.target(in: all, once: "fone"), "fone", "só desta vez vale mais que a lista")
        t.equal(fixed.target(in: [mac, teams], once: "fone"), "mac", "só desta vez acaba quando o aparelho sai")
        t.equal(pin(all, on: false).target(in: all), nil, "no automático não mexe")
        t.equal(pin(all, on: false).target(in: all, once: "fone"), nil, "no automático não mexe nem com escolha antiga")
        var virtual = fixed
        virtual.prefer("teams")
        t.equal(virtual.target(in: all), "teams", "virtual em primeiro foi escolha do usuário")
    }

    private static func editing(_ t: CheckRun) {
        var list = pin([mac, usb, phone, headset])
        list.prefer("fone")
        t.equal(list.list.map(\.uid), ["fone", "mac", "usb", "iphone"], "preferir põe em primeiro")
        list.moveUp("usb")
        t.equal(list.list.map(\.uid), ["fone", "usb", "mac", "iphone"], "subir troca com o de cima")
        list.moveUp("fone")
        t.equal(list.list.first?.uid, "fone", "o primeiro não sobe mais")
        list.prefer("não existe")
        t.equal(list.list.count, 4, "aparelho desconhecido não muda nada")
        list.forget("fone")
        t.equal(list.list.map(\.uid), ["usb", "mac", "iphone"], "tirar da lista")
        let saved = (try? JSONEncoder().encode(list)).flatMap { try? JSONDecoder().decode(AudioPin.self, from: $0) }
        t.equal(saved, list, "a lista salva volta igual")
    }

    private static func patience(_ t: CheckRun) {
        var patience = AudioPatience()
        let start = Date(timeIntervalSince1970: 0)
        let tries = (0..<20).filter { patience.allows(at: start.addingTimeInterval(Double($0) * 0.5)) }.count
        t.equal(tries, AudioPatience.tries, "para de insistir contra outro programa")
        t.expect(patience.allows(at: start.addingTimeInterval(60)), "um minuto depois pode tentar de novo")
    }

    private static func widgets(_ t: CheckRun) {
        let fixed = pin([mac, headset, teams])
        let snapshot = AudioSnapshot(devices: [.mic: [teams, headset, mac]], current: [.mic: "fone"])
        let board = AudioBoard(snapshot: snapshot, pins: [.mic: fixed])
        t.equal(board.items(.mic).map(\.id), ["mac", "fone", "teams"], "widget na ordem da lista")
        t.equal(board.items(.mic).filter(\.inUse).map(\.id), ["fone"], "widget marca o que está em uso")
        t.equal(board.items(.mic).filter(\.pinned).map(\.id), ["mac"], "widget marca o fixo, mesmo com outro em uso")
        t.equal(board.items(.output), [], "sem saída, lista vazia")
        t.equal(AudioBoard(snapshot: snapshot, pins: [:]).items(.mic).filter(\.pinned).count, 0, "no automático nenhum é fixo")
        t.equal(board.items(.mic, fitting: 1).map(\.id), ["fone"], "o que está em uso sempre cabe")
        t.equal(board.items(.mic, fitting: 2).map(\.id), ["mac", "fone"], "e não tira ninguém do lugar à toa")
        let saved = (try? JSONEncoder().encode(board)).flatMap { try? JSONDecoder().decode(AudioBoard.self, from: $0) }
        t.equal(saved, board, "o widget lê o que o app escreveu")

        let now = Date()
        t.expect(AudioRequest(side: "mic", uid: "mac", at: now.addingTimeInterval(-1)).isFresh(now: now), "clique de agora vale")
        t.expect(!AudioRequest(side: "mic", uid: "mac", at: now.addingTimeInterval(-60)).isFresh(now: now), "clique antigo não troca o som ao abrir o app")
    }

    private static func hardware(_ t: CheckRun) {
        let snapshot = AudioHardware.snapshot()
        for side in AudioSide.allCases {
            let devices = snapshot.devices[side] ?? []
            t.equal(Set(devices.map(\.uid)).count, devices.count, "\(side.rawValue): nenhum aparelho repetido (\(devices.count))")
            t.expect(devices.allSatisfy { !$0.uid.isEmpty && !$0.name.isEmpty }, "\(side.rawValue): todos com nome")
        }
        t.expect(!AudioHardware.setDefault("nebula-não-existe", for: .mic), "aparelho que não existe não troca nada")
    }
}
