import SwiftUI

/// "Áudio": which microphone and output to stick to, and the order of the
/// plan B.
struct AudioView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var audio = AudioController.shared

    var body: some View {
        ChannelPage {
            hero
            headsetMicNotice
            ForEach(AudioSide.allCases) { side in
                notices(side)
                card(side)
            }
        }
        .channelToolbar(title: L("Áudio"), subtitle: L("Escolha o microfone e a saída de som, e eles ficam."))
    }

    // MARK: - Hero

    private var hero: some View {
        let temporary = AudioSide.allCases.filter { audio.once[$0] != nil }
        return HeroCard(
            eyebrow: L("Microfone em uso"),
            title: audio.snapshot.device(.mic)?.name ?? L("Nenhum microfone"),
            details: [L("O som sai em: \(audio.snapshot.device(.output)?.name ?? L("nenhuma saída"))")],
            info: .audio
        ) {
            ZStack {
                Circle().fill(.white.opacity(audio.pin(.mic).isOn ? 0.95 : 0.14))
                Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1)
                Image(systemName: "mic.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(audio.pin(.mic).isOn ? theme.heroButtonText : .white)
            }
            .frame(width: 88, height: 88)
            .accessibilityHidden(true)
        } trailing: {
            if !temporary.isEmpty {
                Button(L("Voltar ao fixo")) { temporary.forEach(audio.endOnce) }.buttonStyle(HeroButtonStyle())
            }
        }
    }

    // MARK: - Notices

    @ViewBuilder
    private var headsetMicNotice: some View {
        if audio.snapshot.device(.mic)?.kind == .bluetooth, !audio.pin(.mic).isOn,
           audio.snapshot.devices[.mic]?.contains(where: { $0.kind == .builtIn }) == true {
            NoticeCard(systemImage: "headphones", title: L("O microfone em uso é o do fone Bluetooth"),
                       detail: L("Enquanto um app grava com ele, o som que você ouve no fone também piora.")) {
                Button(L("Fixar o do Mac")) { audio.pinBuiltInMic() }
            }
        }
    }

    @ViewBuilder
    private func notices(_ side: AudioSide) -> some View {
        if audio.gaveUp.contains(side) {
            NoticeCard(systemImage: "exclamationmark.triangle.fill",
                       title: side == .mic ? L("Outro programa está trocando o microfone") : L("Outro programa está trocando a saída de som"),
                       detail: L("O Nebula trocou de volta várias vezes seguidas e parou de insistir.")) {
                Button(L("Tentar de novo")) { audio.insist(side) }
            }
        }
    }

    // MARK: - Lists

    private func card(_ side: AudioSide) -> some View {
        let pin = audio.pin(side)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SectionTitle(side == .mic ? L("Microfone") : L("Saída de som"), info: side == .mic ? .pinnedMic : .pinnedOutput)
                Spacer()
                Text(pin.isOn ? L("Fixo") : L("Automático")).font(.callout).foregroundStyle(.secondary)
                Toggle(side == .mic ? L("Fixar o microfone") : L("Fixar a saída de som"),
                       isOn: Binding(get: { pin.isOn }, set: { audio.setOn($0, side) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .focusable(false)   // or the page scrolls up to it
            }
            Text(state(side)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(pin.list.enumerated()), id: \.element.id) { index, device in
                    if index > 0 { Divider() }
                    row(device, index: index, side: side)
                }
            }
        }
        .nebulaCard()
    }

    private func state(_ side: AudioSide) -> String {
        guard audio.pin(side).isOn else { return L("O macOS decide, e costuma trocar quando um fone conecta.") }
        if let uid = audio.once[side], let name = audio.snapshot.devices[side]?.first(where: { $0.uid == uid })?.name {
            return L("Só desta vez: \(name). Volta ao fixo quando ele desconectar ou quando você quiser.")
        }
        guard audio.usual(side) != nil else { return L("Nenhum da lista está conectado, então o macOS decide.") }
        if let fix = audio.fixes[side], audio.snapshot.device(side)?.name == fix.to {
            return L("Às \(LocalDate.clock(fix.at)) o Mac trocou para \(fix.from), e o Nebula voltou para \(fix.to).")
        }
        return L("Usa o primeiro da lista que estiver conectado.")
    }

    private func row(_ device: AudioDevice, index: Int, side: AudioSide) -> some View {
        let connected = audio.snapshot.has(device.uid, side)
        let inUse = audio.snapshot.current[side] == device.uid
        let isOn = audio.pin(side).isOn
        return HStack(spacing: 12) {
            if isOn {
                Text("\(index + 1)").font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary).frame(width: 16)
            }
            Image(systemName: device.kind.systemImage(side)).frame(width: 22).foregroundStyle(inUse ? Color.primary : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name).font(.callout.weight(inUse ? .semibold : .regular)).lineLimit(1)
                    if inUse { StatusPill(text: L("em uso"), tint: .green) }
                }
                Text(connected ? device.kind.title : L("\(device.kind.title) · indisponível")).font(.caption).foregroundStyle(.secondary)
            }
            .opacity(connected ? 1 : 0.6)
            Spacer(minLength: 8)
            Group {
                if connected && !inUse {
                    Button(isOn ? L("Só desta vez") : L("Usar")) { audio.use(device.uid, side) }
                }
                if isOn && index > 0 {
                    Button(L("Preferir")) { audio.prefer(device.uid, side) }
                        .help(L("Passa para o primeiro lugar da lista"))
                }
                if isOn && index > 1 {
                    Button { audio.moveUp(device.uid, side) } label: { Image(systemName: "arrow.up") }
                        .help(L("Subir na lista"))
                        .accessibilityLabel(L("Subir \(device.name) na lista"))
                }
                if !connected {
                    Button { audio.forget(device.uid, side) } label: { Image(systemName: "xmark") }
                        .help(L("Tirar da lista. Ele volta quando conectar de novo."))
                        .accessibilityLabel(L("Tirar \(device.name) da lista"))
                }
            }
            .buttonStyle(.bordered)
            .foregroundStyle(Color.primary)
        }
        .padding(.vertical, 9)
    }
}
