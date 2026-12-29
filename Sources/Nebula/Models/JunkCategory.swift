import Foundation

/// One scanned junk item: a path plus its computed size. Several items are
/// grouped under a `JunkCategoryResult`.
struct JunkItem: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    /// The path in its one comparable spelling, see `JunkRules.key`.
    let key: String
    let size: Int64
    /// Shown instead of the file name when that alone says too little
    /// ("node_modules" of which project?).
    let title: String?
    /// Off by default for anything the user should double-check before removing.
    var selected: Bool
    /// It is the cache of an app that is running.
    var appIsOpen = false
    /// The user asked to never remove this path; it stays out of list and sums.
    var neverRemove = false

    init(url: URL, size: Int64, selected: Bool, title: String? = nil) {
        self.url = url
        self.key = JunkRules.key(for: url)
        self.size = size
        self.selected = selected
        self.title = title
    }

    var name: String { title ?? url.lastPathComponent }
}

struct JunkCategoryResult: Identifiable {
    let id = UUID()
    let kind: JunkCategoryKind
    var items: [JunkItem]

    var visibleItems: [JunkItem] { items.filter { !$0.neverRemove } }
    var totalSize: Int64 { visibleItems.reduce(0) { $0 + $1.size } }
}

enum JunkCategoryKind: String, CaseIterable, Identifiable {
    case userCaches
    case devCaches
    case aiTools
    case xcode
    case userLogs
    case deviceBackups
    case incompleteDownloads
    case installers
    case projectArtifacts
    case dotCache

    var id: String { rawValue }

    var title: String {
        switch self {
        case .userCaches: return L("Caches de usuário")
        case .devCaches: return L("Caches de desenvolvimento")
        case .aiTools: return L("Ferramentas de IA")
        case .xcode: return L("Lixo do Xcode")
        case .userLogs: return L("Logs de usuário")
        case .deviceBackups: return L("Backups de dispositivo")
        case .incompleteDownloads: return L("Downloads incompletos")
        case .installers: return L("Instaladores")
        case .projectArtifacts: return L("Artefatos de projeto")
        case .dotCache: return L("Outros caches (~/.cache)")
        }
    }

    var summary: String {
        switch self {
        case .userCaches: return L("Arquivos temporários que os apps reconstroem quando precisam.")
        case .devCaches: return L("Caches de gerenciadores de pacotes: npm, pnpm, Bun, Gradle, Cargo.")
        case .aiTools: return L("Caches de editores e CLIs de IA. Conversas e configurações não são tocadas.")
        case .xcode: return L("DerivedData, símbolos de dispositivo e caches do simulador.")
        case .userLogs: return L("Logs de atividade e relatórios de falha dos apps.")
        case .deviceBackups: return L("Backups de iPhone/iPad neste Mac. Um deles pode ser a única cópia: escolha um por um.")
        case .incompleteDownloads: return L("Downloads interrompidos na pasta Downloads.")
        case .installers: return L("Imagens de disco e pacotes na pasta Downloads. Escolha um por um.")
        case .projectArtifacts: return L("O que um build ou install recria sozinho: node_modules, dist, .build, .next, .turbo, target. Só entra o que tem o arquivo do projeto ao lado.")
        case .dotCache: return L("Caches de ferramentas de linha de comando.")
        }
    }

    /// Whether items in this category start pre-selected for removal. Categories
    /// that can hold something irreplaceable (backups, installers) start unchecked.
    var selectedByDefault: Bool {
        switch self {
        case .deviceBackups, .installers, .incompleteDownloads, .projectArtifacts:
            return false
        default:
            return true
        }
    }

    /// Categories that list folders of ~/Library/Caches, named after the app.
    var holdsAppCaches: Bool {
        [.userCaches, .devCaches, .aiTools].contains(self)
    }
}
