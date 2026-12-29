import SwiftUI

/// What the popup of an info icon says: what the thing is for, then each
/// choice in it. All the texts live here, so they are easy to review.
struct InfoText {
    let title: String
    let intro: String
    var items: [(name: String, text: String)] = []
}

/// A discreet "i" that opens the explanation next to it.
struct InfoButton: View {
    let info: InfoText
    /// For the icon only: the popup has its own background.
    var color: Color = .secondary
    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 13))
                .foregroundStyle(color)
                .padding(4)   // easier to hit, without looking bigger
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-4)
        .help(L("Para que serve"))
        .accessibilityLabel(L("Para que serve: \(info.title)"))
        .popover(isPresented: $isShown, arrowEdge: .bottom) { InfoPopup(info: info) }
    }
}

struct InfoPopup: View {
    let info: InfoText

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(info.title).font(.headline)
            Text(info.intro)
            ForEach(info.items, id: \.name) { item in
                Text("\(Text(item.name + ":").fontWeight(.semibold)) \(item.text)")
            }
        }
        .font(.callout)
        .foregroundStyle(Color.primary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 320, alignment: .leading)
        .padding(16)
    }
}

// MARK: - Manter acordado

extension InfoText {
    static func awake(hasBattery: Bool) -> InfoText {
        InfoText(
            title: L("Manter acordado"),
            intro: L("O Mac dorme quando você fica um tempo sem mexer nele. Ligue isto quando ele precisar continuar trabalhando sem você, como num download demorado."),
            items: [(L("Quando acaba"), L("no fim do tempo, quando você desliga ou se o Nebula for fechado. Aí o Mac volta a dormir normalmente."))]
                + (hasBattery ? [(L("Tampa fechada"), L("sem monitor externo, o Mac dorme mesmo com isto ligado."))] : [])
        )
    }

    static var duration: InfoText { InfoText(
        title: L("Por quanto tempo"),
        intro: L("Use quando você sabe de quanto tempo precisa. Tocar numa opção já liga."),
        items: [
            (L("15 min a 4 h"), L("conta a partir de agora.")),
            (L("Sem limite"), L("fica acordado até você desligar.")),
            (L("Até às"), L("fica acordado até essa hora. Se ela já passou hoje, vale a de amanhã.")),
        ]
    ) }

    static var untilDone: InfoText { InfoText(
        title: L("Até algo terminar"),
        intro: L("Use quando você não sabe quanto vai demorar. O Nebula espera o que você escolher na lista e só então deixa o Mac dormir."),
        items: [
            (L("Comandos em andamento"), L("o que está rodando no Terminal, como uma compilação. Espera o comando terminar.")),
            (L("Apps abertos"), L("espera o app fechar. Ele não sabe se um vídeo acabou de exportar com o app ainda aberto.")),
            (L("Tempo máximo"), L("para de esperar depois desse tempo, mesmo sem ter terminado.")),
            (L("E depois"), L("o que fazer quando terminar: nada, apagar as telas ou pôr o Mac para dormir.")),
        ]
    ) }

    static var screens: InfoText { InfoText(
        title: L("Telas"),
        intro: L("Escolhe o que acontece com as telas enquanto o Mac fica acordado."),
        items: [
            (L("Todas ligadas"), L("nada apaga. Bom para apresentação ou vídeo.")),
            (L("Só a externa"), L("a tela do Mac fica preta e você usa só o monitor.")),
            (L("Podem apagar"), L("as telas apagam como sempre, mas o Mac continua trabalhando. É a que gasta menos.")),
        ]
    ) }

    static var lowBattery: InfoText { InfoText(
        title: L("Parar com bateria fraca"),
        intro: L("Evita que o Manter acordado gaste sua bateria toda. Fora da tomada, quando a carga chega nesse valor, ele se desliga e o Mac volta a poder dormir."),
        items: [(L("Na tomada"), L("não faz nada."))]
    ) }
}

// MARK: - Agendamento

extension InfoText {
    static var schedule: InfoText { InfoText(
        title: L("Agendamento"),
        intro: L("Faz o Mac ligar, dormir ou desligar sozinho nos dias e horários que você escolher. Por exemplo: acordar às 8:30 nos dias úteis e desligar às 19:00."),
        items: [
            (L("Salvar"), L("nada vale antes dele. Pede a senha porque a regra fica gravada no Mac.")),
            (L("Nebula fechado"), L("funciona do mesmo jeito. O próprio Mac renova o agendamento todo dia e quando liga.")),
        ]
    ) }

    static var week: InfoText { InfoText(
        title: L("Sua semana"),
        intro: L("Mostra o que as regras ligadas fazem em cada dia. O dia de hoje fica destacado."),
        items: [(L("Pulado"), L("nenhuma regra roda nesse dia, por causa de uma pausa, um feriado ou um dia que você pulou."))]
    ) }

    static func rules(fileVaultOn: Bool) -> InfoText {
        InfoText(
            title: L("Regras"),
            intro: L("Cada regra é uma ação, um horário e os dias em que ela vale. Dá para ter quantas quiser."),
            items: [
                (L("Ligar/Acordar"), L("liga ou acorda o Mac e deixa a tela acesa por \(PowerScripts.stayAwakeMinutes) minutos.")),
                (L("Dormir"), L("põe o Mac para dormir. Seus apps continuam abertos.")),
                (L("Desligar", in: "agenda"), L("desliga o Mac por completo.")),
            ] + (fileVaultOn ? [("FileVault", L("está ligado neste Mac. Dormindo, ele acorda normalmente. Desligado, ele liga, mas para na tela de senha, e os \(PowerScripts.stayAwakeMinutes) minutos de tela acesa não valem ali."))] : [])
        )
    }

    static var skips: InfoText { InfoText(
        title: L("Pausas e feriados"),
        intro: L("Dias em que as regras não rodam. Você não precisa desligar cada uma e lembrar de ligar de novo."),
        items: [
            (L("Pausar até"), L("para tudo até o dia escolhido, como nas férias.")),
            (L("Pular feriados nacionais"), L("o Mac não liga nem desliga sozinho nesses dias.")),
            (L("Pular um dia"), L("para só naquele dia.")),
        ]
    ) }

    static var inSystem: InfoText { InfoText(
        title: L("No sistema agora"),
        intro: L("O que já está gravado no Mac e vai acontecer. Se for diferente das suas regras, falta tocar em Salvar.")
    ) }
}

// MARK: - Tampa mágica, Apps abertos e Áudio

extension InfoText {
    static var magicLid: InfoText { InfoText(
        title: L("Tampa mágica"),
        intro: L("Para quem usa o Mac com um monitor e não quer ver a tela do Mac. Você abaixa um pouco a tampa, sem fechar, e só a tela do Mac apaga. Levantou, ela volta."),
        items: [
            (L("Segunda tela"), L("sem uma conectada, a tela do Mac nunca apaga.")),
            (L("Voltar sem mexer na tampa"), L("dê dois cliques na tela preta, ou clique nela e aperte Esc.")),
            (L("Mac acordado"), L("ela não impede o Mac de dormir. Para isso, ligue também o Manter acordado.")),
        ]
    ) }

    static var lidAngle: InfoText { InfoText(
        title: L("Ângulo"),
        intro: L("O quanto você precisa abaixar a tampa para a tela apagar. Com 90° ela está em pé, e quanto menor o número, mais você abaixa."),
        items: [(L("Para escolher"), L("deixe a tampa na posição que você quer, veja o ângulo que aparece aqui e escolha um número um pouco maior."))]
    ) }

    static var openApps: InfoText { InfoText(
        title: L("Memória em uso"),
        intro: L("A memória guarda o que está aberto. O Mac usa bastante mesmo quando está tudo bem, então número alto sozinho não é problema. Feche apps se o Mac estiver lento."),
        items: [
            (L("Memória do app"), L("soma o app e os processos que ele abriu, como as abas do Chrome. As abas do Safari ficam de fora, porque o macOS cuida delas à parte.")),
            (L("Processador"), L("100% é um núcleo inteiro, e este Mac tem \(ProcessInfo.processInfo.activeProcessorCount). Um app parado que fica perto de 100% por muito tempo pode ter travado.")),
        ]
    ) }

    static var closingApps: InfoText { InfoText(
        title: L("Fechar ou forçar"),
        intro: L("O Finder e o Nebula não aparecem aqui. Fechar o Terminal também encerra os comandos que estão rodando nele."),
        items: [
            (L("Fechar"), L("igual a ⌘Q. Se tiver algo para salvar, o app pergunta antes.")),
            (L("Forçar"), L("encerra na hora, para quando o app travou. O que não foi salvo se perde.")),
        ]
    ) }

    static var heavyProcesses: InfoText { InfoText(
        title: L("Processos pesados"),
        intro: L("Programas sem janela que não são apps, como emuladores, servidores e comandos esquecidos. Só aparecem quando usam mais de 300 MB de memória ou metade de um núcleo do processador."),
        items: [
            (L("Se você não conhece"), L("não feche. Pode ser parte de algo que você está usando.")),
            (L("Fechar"), L("pede para ele terminar. Ele não pergunta se você quer salvar.")),
            (L("Forçar"), L("encerra na hora ele e tudo que ele abriu.")),
        ]
    ) }

    static var backgroundApps: InfoText { InfoText(
        title: L("Em segundo plano"),
        intro: L("Apps sem ícone no Dock, quase sempre os da barra de menus. Fechar para o que eles fazem até você abrir de novo, como sincronizar arquivos ou proteger o Mac."),
        items: [(L("Do macOS"), L("as peças do próprio sistema não aparecem."))]
    ) }

    static var audio: InfoText { InfoText(
        title: L("Áudio"),
        intro: L("Quando um fone Bluetooth conecta, o macOS costuma passar o som e o microfone para ele. Aqui você escolhe o que usar, e o Nebula troca de volta."),
        items: [
            (L("Por que não usar o microfone do fone"), L("com ele ligado, o fone entra em modo de ligação: sua voz sai abafada e o som que você ouve também piora.")),
            (L("Teams, Zoom e Meet"), L("se o app tiver um microfone próprio escolhido, vale o dele. Escolha lá o padrão do sistema.")),
            (L("Nebula aberto"), L("só funciona com ele aberto, nem que seja só na barra de menus. Nas Configurações dá para abrir junto com o Mac.")),
            ("Widgets", L("há um do microfone, um da saída e um com os dois. Clique num aparelho para trocar.")),
        ]
    ) }

    static var pinnedMic: InfoText { InfoText(
        title: L("Microfone"),
        intro: L("Fixo, o Nebula usa o primeiro da lista que estiver conectado. Se ele sair, passa para o próximo, e volta quando ele reaparecer."),
        items: [
            (L("Preferir"), L("põe em primeiro lugar.")),
            (L("Só desta vez"), L("usa outro agora, sem mudar a lista. Acaba quando ele desconecta ou quando você toca em Voltar ao fixo.")),
            (L("Nos Ajustes do macOS"), L("trocar por lá não segura enquanto estiver fixo. Troque por aqui ou pela barra de menus.")),
            (L("Tampa fechada"), L("o microfone do MacBook não funciona, então vale o próximo da lista.")),
            (L("Virtuais"), L("criados por apps como o Teams. Só são usados se você puser em primeiro.")),
        ]
    ) }

    static var pinnedOutput: InfoText { InfoText(
        title: L("Saída de som"),
        intro: L("Onde você ouve. É separada do microfone: dá para ouvir no fone e falar pelo Mac."),
        items: [
            (L("Automático"), L("o som vai para o fone quando ele conecta. É o melhor para a maioria.")),
            (L("Fixo"), L("fica sempre no primeiro da lista que estiver conectado. Para o fone ter a vez dele, deixe em primeiro.")),
        ]
    ) }

    /// For `--render infoPopups`.
    static var all: [InfoText] { [
        .awake(hasBattery: true), .duration, .untilDone, .screens, .lowBattery,
        .schedule, .week, .rules(fileVaultOn: true), .skips, .inSystem, .magicLid, .lidAngle,
        .openApps, .closingApps, .heavyProcesses, .backgroundApps,
        .audio, .pinnedMic, .pinnedOutput,
    ] }
}
