import Foundation

enum StartupItemKind: String {
    case loginItem
    case agent
    case service

    var title: String {
        switch self {
        case .loginItem: return L("Item de login")
        case .agent: return L("Agente em segundo plano")
        case .service: return L("Serviço do sistema")
        }
    }
}

struct StartupItem: Identifiable, Hashable {
    var id: String { "\(kind.rawValue)|\(name)|\(plistURL?.path ?? path ?? "")" }
    let name: String
    let kind: StartupItemKind
    /// nil for AppleScript-managed login items (no plist on disk).
    let plistURL: URL?
    /// What launchd calls it. Comes from inside the plist: the file name may
    /// be different. nil when the plist has none, and then launchd ignores it.
    var label: String?
    /// The app a login item opens.
    var path: String?
    var enabled: Bool
    /// Moved to DisabledLaunchAgents by an older Nebula.
    var movedAside = false

    var isIgnored: Bool { kind != .loginItem && label == nil }
}
