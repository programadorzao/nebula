import SwiftUI

/// "Tampa mágica": the option, the live angle and the chosen angle.
struct MagicLidView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var magicLid = MagicLidController.shared
    @ObservedObject private var awake = AwakeController.shared

    var body: some View {
        ChannelPage {
            if let explanation = magicLid.sensorState?.explanation {
                NoticeCard(systemImage: "exclamationmark.triangle.fill", title: L("Não funciona neste Mac"), detail: explanation) { EmptyView() }
            } else {
                hero
                angleCard
            }
        }
        .channelToolbar(title: L("Tampa mágica"), subtitle: L("Abaixe um pouco a tampa e fique só com a segunda tela."))
        .onAppear { magicLid.look() }
    }

    // MARK: - Hero

    private var hero: some View {
        let text = heroText
        return HeroCard(eyebrow: magicLid.isOn ? L("Ligada") : L("Desligada"), title: text.title, details: [text.detail], info: .magicLid) {
            ZStack {
                Circle().fill(.white.opacity(magicLid.isOn ? 0.95 : 0.14))
                Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1)
                Image(systemName: Channel.magicLid.systemImage)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(magicLid.isOn ? theme.heroButtonText : .white)
            }
            .frame(width: 88, height: 88)
            .accessibilityHidden(true)
        } trailing: {
            Button(magicLid.isOn ? L("Desligar") : L("Ligar")) { magicLid.isOn.toggle() }
                .buttonStyle(HeroButtonStyle(prominent: !magicLid.isOn))
        }
    }

    private var heroText: (title: String, detail: String) {
        guard magicLid.isOn else {
            return (L("A tampa não muda nada"), L("Ligue para apagar a tela do Mac só abaixando a tampa."))
        }
        guard awake.externalScreenAvailable else {
            return (L("Esperando uma segunda tela"), L("Sem ela, a tela do Mac nunca apaga."))
        }
        switch magicLid.lid.state {
        case .on: return (L("Pronta"), L("Abaixe a tampa até menos de \(magicLid.threshold)° para apagar a tela do Mac."))
        case .dark: return (L("Tela do Mac apagada"), L("Levante a tampa, ou dê dois cliques nela, para trazer de volta."))
        case .keptOn: return (L("Tela mantida ligada"), L("Levante a tampa e abaixe de novo para ela voltar a apagar."))
        }
    }

    // MARK: - Cards

    private var angleCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionTitle(L("Ângulo"), info: .lidAngle)
                Spacer()
                if let angle = magicLid.angle {
                    Text(magicLid.isWatching ? L("agora: \(angle)°") : L("última leitura: \(angle)°"))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                Text(L("Apagar abaixo de \(magicLid.threshold)°")).font(.callout.monospacedDigit())
                Slider(value: Binding(get: { Double(magicLid.threshold) }, set: { magicLid.threshold = Int($0.rounded()) }),
                       in: Double(MagicLid.thresholds.lowerBound)...Double(MagicLid.thresholds.upperBound), step: 5)
                    .accessibilityLabel(L("Ângulo para apagar a tela"))
            }
        }
        .nebulaCard()
    }
}
