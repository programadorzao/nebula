import Foundation

struct InstalledApp: Identifiable, Hashable {
    let id = UUID()
    /// The name Finder shows (the file name): "Visual Studio Code", not the
    /// "Code" its Info.plist calls itself.
    let name: String
    let bundleIdentifier: String?
    let url: URL
    let size: Int64
    /// Every name the app may have used for its folders (Info.plist names too).
    var names: [String] = []
    /// Set when `url` is only a link to an app that lives somewhere else.
    var aliasTarget: URL?
    /// nil when the app may be removed.
    var protection: AppProtection?
}

/// Why an entry in the list can't be uninstalled from here.
enum AppProtection: Hashable {
    case apple, nebula, alias(URL), unknownIdentifier

    var explanation: String {
        switch self {
        case .apple: return L("App da Apple. O Nebula não remove apps do sistema.")
        case .nebula: return L("Este é o próprio Nebula. Para remover, arraste para a Lixeira pelo Finder.")
        case .alias(let target): return L("Isto é só um atalho para \(target.path). Para remover, escolha o app original.")
        case .unknownIdentifier: return L("Este app não tem identificador, então não dá para saber o que é dele.")
        }
    }
}

struct AppLeftover: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let size: Int64
    let certain: Bool
    var selected: Bool

    /// Only what is certainly the app's own comes marked.
    init(url: URL, size: Int64, certain: Bool) {
        self.url = url
        self.size = size
        self.certain = certain
        self.selected = certain
    }
}
