import Foundation

enum TuneUpTaskID: String, CaseIterable, Identifiable {
    case freeMemory
    case flushDNS
    case reindexSpotlight
    case resetQuickLook
    case rebuildLaunchServices
    case rebuildFonts
    case deleteSnapshots
    case verifyDisk

    var id: String { rawValue }

    var name: String {
        switch self {
        case .freeMemory: return L("Esvaziar o cache de disco")
        case .flushDNS: return L("Limpar cache de DNS")
        case .reindexSpotlight: return L("Reindexar o Spotlight")
        case .resetQuickLook: return L("Limpar prévias do Quick Look")
        case .rebuildLaunchServices: return L("Limpar o menu \"Abrir com\"")
        case .rebuildFonts: return L("Refazer o banco de fontes")
        case .deleteSnapshots: return L("Apagar snapshots locais do Time Machine")
        case .verifyDisk: return L("Verificar o disco de inicialização")
        }
    }

    /// What the command really does, not what one would like it to do.
    var purpose: String {
        switch self {
        case .freeMemory: return L("Joga fora os arquivos que o macOS guarda na memória para abrir mais rápido. Não mexe na memória dos apps, e o Mac pode ficar um pouco mais lento até o cache se refazer.")
        case .flushDNS: return L("Esquece os endereços de sites já consultados. Serve quando um site mudou de endereço e o Mac ainda vai para o antigo.")
        case .reindexSpotlight: return L("Apaga o índice da busca e deixa o macOS criar outro. Serve quando a busca não encontra arquivos que existem.")
        case .resetQuickLook: return L("Apaga as miniaturas guardadas. Serve quando a barra de espaço ou o Finder mostram uma versão antiga do arquivo.")
        case .rebuildLaunchServices: return L("Tira do registro os apps que já não existem e registra de novo os instalados. Um app repetido continua se houver duas cópias dele no disco.")
        case .rebuildFonts: return L("Apaga o registro de fontes, que o macOS refaz quando você sai da conta. Serve quando um app mostra letras corrompidas.")
        case .deleteSnapshots: return L("Apaga as versões locais do Time Machine guardadas neste Mac. Os backups no disco externo ficam. O macOS já faz isso sozinho quando falta espaço.")
        case .verifyDisk: return L("Só lê o disco e avisa se encontrar erro. Não conserta nada. O Mac pode travar por alguns instantes durante a leitura.")
        }
    }

    /// What is lost, for the tasks that ask before running. nil runs directly.
    var confirmation: (title: String, message: String, button: String)? {
        switch self {
        case .reindexSpotlight:
            return (L("Apagar o índice do Spotlight?"),
                    L("A busca fica incompleta até o macOS indexar tudo de novo. Pode levar de minutos a horas, com o Mac mais lento e gastando mais bateria."),
                    L("Apagar e reindexar"))
        case .rebuildFonts:
            return (L("Apagar o banco de fontes?"),
                    L("Você pode perder coleções do Catálogo de Fontes, fontes que desligou e fontes ativadas fora das pastas padrão. Só faz efeito depois de sair da conta ou reiniciar."),
                    L("Apagar banco de fontes"))
        case .deleteSnapshots:
            return (L("Apagar os snapshots locais?"),
                    L("Você perde as versões antigas de arquivos que só existem nesses snapshots. Isso não pode ser desfeito."),
                    L("Apagar snapshots"))
        default:
            return nil
        }
    }

    var icon: String {
        switch self {
        case .freeMemory: return "memorychip"
        case .flushDNS: return "network"
        case .reindexSpotlight: return "magnifyingglass"
        case .resetQuickLook: return "eye"
        case .rebuildLaunchServices: return "square.on.square"
        case .rebuildFonts: return "textformat"
        case .deleteSnapshots: return "clock.arrow.circlepath"
        case .verifyDisk: return "checkmark.shield"
        }
    }

    var needsAdmin: Bool {
        switch self {
        case .freeMemory, .flushDNS, .reindexSpotlight, .deleteSnapshots:
            return true
        case .resetQuickLook, .rebuildLaunchServices, .rebuildFonts, .verifyDisk:
            return false
        }
    }
}

enum TuneUpTaskStatus: Equatable {
    case idle
    case running
    case success(String)
    case failure(String)
    /// The user closed the password dialog: nothing ran, nothing is wrong.
    case cancelled
}
