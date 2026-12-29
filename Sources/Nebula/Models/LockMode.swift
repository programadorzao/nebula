import Foundation

/// The four things Proteção can lock, independently or together. "Geral"
/// isn't its own mechanism — it's a shortcut that engages all three at once.
enum LockMode: String, CaseIterable, Identifiable {
    case keyboard, mouse, screen, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keyboard: return L("Teclado")
        case .mouse: return L("Mouse")
        case .screen: return L("Tela")
        case .all: return L("Geral")
        }
    }

    var subtitle: String {
        switch self {
        case .keyboard: return L("Nenhuma tecla faz efeito — limpe o teclado à vontade.")
        case .mouse: return L("Cliques e movimento do mouse não fazem nada.")
        case .screen: return L("Escurece a tela, sem bloquear nem desligar o Mac.")
        case .all: return L("Teclado, mouse e tela ao mesmo tempo.")
        }
    }

    var systemImage: String {
        switch self {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .screen: return "moon.fill"
        case .all: return "lock.shield"
        }
    }

    /// Which individual mechanisms this mode engages.
    var components: Set<LockComponent> {
        switch self {
        case .keyboard: return [.keyboard]
        case .mouse: return [.mouse]
        case .screen: return [.screen]
        case .all: return [.keyboard, .mouse, .screen]
        }
    }
}

/// The actual mechanisms, as opposed to `LockMode` which is what the UI
/// offers. `.all` maps to all three `LockComponent`s at once.
enum LockComponent: Hashable {
    case keyboard, mouse, screen
}
