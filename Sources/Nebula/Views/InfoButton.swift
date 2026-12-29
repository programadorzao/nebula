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
        .help("Para que serve")
        .accessibilityLabel("Para que serve: \(info.title)")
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
            title: "Manter acordado",
            intro: "O Mac dorme quando você fica um tempo sem mexer nele. Ligue isto quando ele precisar continuar trabalhando sem você, como num download demorado.",
            items: [("Quando acaba", "no fim do tempo, quando você desliga ou se o Nebula for fechado. Aí o Mac volta a dormir normalmente.")]
                + (hasBattery ? [("Tampa fechada", "sem monitor externo, o Mac dorme mesmo com isto ligado.")] : [])
        )
    }

    static let duration = InfoText(
        title: "Por quanto tempo",
        intro: "Use quando você sabe de quanto tempo precisa. Tocar numa opção já liga.",
        items: [
            ("15 min a 4 h", "conta a partir de agora."),
            ("Sem limite", "fica acordado até você desligar."),
            ("Até às", "fica acordado até essa hora. Se ela já passou hoje, vale a de amanhã."),
        ]
    )

    static let untilDone = InfoText(
        title: "Até algo terminar",
        intro: "Use quando você não sabe quanto vai demorar. O Nebula espera o que você escolher na lista e só então deixa o Mac dormir.",
        items: [
            ("Comandos em andamento", "o que está rodando no Terminal, como uma compilação. Espera o comando terminar."),
            ("Apps abertos", "espera o app fechar. Ele não sabe se um vídeo acabou de exportar com o app ainda aberto."),
            ("Tempo máximo", "para de esperar depois desse tempo, mesmo sem ter terminado."),
            ("E depois", "o que fazer quando terminar: nada, apagar as telas ou pôr o Mac para dormir."),
        ]
    )

    static let screens = InfoText(
        title: "Telas",
        intro: "Escolhe o que acontece com as telas enquanto o Mac fica acordado.",
        items: [
            ("Todas ligadas", "nada apaga. Bom para apresentação ou vídeo."),
            ("Só a externa", "a tela do Mac fica preta e você usa só o monitor."),
            ("Podem apagar", "as telas apagam como sempre, mas o Mac continua trabalhando. É a que gasta menos."),
        ]
    )

    static let lowBattery = InfoText(
        title: "Parar com bateria fraca",
        intro: "Evita que o Manter acordado gaste sua bateria toda. Fora da tomada, quando a carga chega nesse valor, ele se desliga e o Mac volta a poder dormir.",
        items: [("Na tomada", "não faz nada.")]
    )
}

// MARK: - Agendamento

extension InfoText {
    static let schedule = InfoText(
        title: "Agendamento",
        intro: "Faz o Mac ligar, dormir ou desligar sozinho nos dias e horários que você escolher. Por exemplo: acordar às 8:30 nos dias úteis e desligar às 19:00.",
        items: [
            ("Salvar", "nada vale antes dele. Pede a senha porque a regra fica gravada no Mac."),
            ("Nebula fechado", "funciona do mesmo jeito. O próprio Mac renova o agendamento todo dia e quando liga."),
        ]
    )

    static let week = InfoText(
        title: "Sua semana",
        intro: "Mostra o que as regras ligadas fazem em cada dia. O dia de hoje fica destacado.",
        items: [("Pulado", "nenhuma regra roda nesse dia, por causa de uma pausa, um feriado ou um dia que você pulou.")]
    )

    static func rules(fileVaultOn: Bool) -> InfoText {
        InfoText(
            title: "Regras",
            intro: "Cada regra é uma ação, um horário e os dias em que ela vale. Dá para ter quantas quiser.",
            items: [
                ("Ligar/Acordar", "liga ou acorda o Mac e deixa a tela acesa por \(PowerScripts.stayAwakeMinutes) minutos."),
                ("Dormir", "põe o Mac para dormir. Seus apps continuam abertos."),
                ("Desligar", "desliga o Mac por completo."),
            ] + (fileVaultOn ? [("FileVault", "está ligado neste Mac. Dormindo, ele acorda normalmente. Desligado, ele liga, mas para na tela de senha, e os \(PowerScripts.stayAwakeMinutes) minutos de tela acesa não valem ali.")] : [])
        )
    }

    static let skips = InfoText(
        title: "Pausas e feriados",
        intro: "Dias em que as regras não rodam. Você não precisa desligar cada uma e lembrar de ligar de novo.",
        items: [
            ("Pausar até", "para tudo até o dia escolhido, como nas férias."),
            ("Pular feriados nacionais", "o Mac não liga nem desliga sozinho nesses dias."),
            ("Pular um dia", "para só naquele dia."),
        ]
    )

    static let inSystem = InfoText(
        title: "No sistema agora",
        intro: "O que já está gravado no Mac e vai acontecer. Se for diferente das suas regras, falta tocar em Salvar."
    )
}

// MARK: - Tampa mágica e Apps abertos

extension InfoText {
    static let magicLid = InfoText(
        title: "Tampa mágica",
        intro: "Para quem usa o Mac com um monitor e não quer ver a tela do Mac. Você abaixa um pouco a tampa, sem fechar, e só a tela do Mac apaga. Levantou, ela volta.",
        items: [
            ("Segunda tela", "sem uma conectada, a tela do Mac nunca apaga."),
            ("Voltar sem mexer na tampa", "dê dois cliques na tela preta, ou clique nela e aperte Esc."),
            ("Mac acordado", "ela não impede o Mac de dormir. Para isso, ligue também o Manter acordado."),
        ]
    )

    static let lidAngle = InfoText(
        title: "Ângulo",
        intro: "O quanto você precisa abaixar a tampa para a tela apagar. Com 90° ela está em pé, e quanto menor o número, mais você abaixa.",
        items: [("Para escolher", "deixe a tampa na posição que você quer, veja o ângulo que aparece aqui e escolha um número um pouco maior.")]
    )

    static let openApps = InfoText(
        title: "Memória em uso",
        intro: "A memória guarda o que está aberto. O Mac usa bastante mesmo quando está tudo bem, então número alto sozinho não é problema. Feche apps se o Mac estiver lento.",
        items: [
            ("Memória do app", "soma o app e os processos que ele abriu, como as abas do Chrome. As abas do Safari ficam de fora, porque o macOS cuida delas à parte."),
            ("Processador", "100% é um núcleo inteiro, e este Mac tem \(ProcessInfo.processInfo.activeProcessorCount). Um app parado que fica perto de 100% por muito tempo pode ter travado."),
        ]
    )

    static let closingApps = InfoText(
        title: "Fechar ou forçar",
        intro: "O Finder e o Nebula não aparecem aqui. Fechar o Terminal também encerra os comandos que estão rodando nele.",
        items: [
            ("Fechar", "igual a ⌘Q. Se tiver algo para salvar, o app pergunta antes."),
            ("Forçar", "encerra na hora, para quando o app travou. O que não foi salvo se perde."),
        ]
    )

    static let heavyProcesses = InfoText(
        title: "Processos pesados",
        intro: "Programas sem janela que não são apps, como emuladores, servidores e comandos esquecidos. Só aparecem quando usam mais de 300 MB de memória ou metade de um núcleo do processador.",
        items: [
            ("Se você não conhece", "não feche. Pode ser parte de algo que você está usando."),
            ("Fechar", "pede para ele terminar. Ele não pergunta se você quer salvar."),
            ("Forçar", "encerra na hora ele e tudo que ele abriu."),
        ]
    )

    static let backgroundApps = InfoText(
        title: "Em segundo plano",
        intro: "Apps sem ícone no Dock, quase sempre os da barra de menus. Fechar para o que eles fazem até você abrir de novo, como sincronizar arquivos ou proteger o Mac.",
        items: [("Do macOS", "as peças do próprio sistema não aparecem.")]
    )

    /// For `--render infoPopups`.
    static let all: [InfoText] = [
        .awake(hasBattery: true), .duration, .untilDone, .screens, .lowBattery,
        .schedule, .week, .rules(fileVaultOn: true), .skips, .inSystem, .magicLid, .lidAngle,
        .openApps, .closingApps, .heavyProcesses, .backgroundApps,
    ]
}
