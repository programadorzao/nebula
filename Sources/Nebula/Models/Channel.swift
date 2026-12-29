import Foundation

enum Channel: String, CaseIterable, Identifiable {
    case home, junk, large, duplicates, startup, lens, disks, trash, apps, tuneUp, protection, openApps, awake, powerSchedule, magicLid, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Início"
        case .junk: return "Lixo do Sistema"
        case .large: return "Grandes e Antigos"
        case .duplicates: return "Duplicados"
        case .startup: return "Itens de Login"
        case .lens: return "Lupa de Espaço"
        case .disks: return "Discos"
        case .trash: return "Lixeira"
        case .apps: return "Desinstalador"
        case .tuneUp: return "Tune-up"
        case .protection: return "Bloqueios"
        case .openApps: return "Apps abertos"
        case .powerSchedule: return "Agendamento"
        case .awake: return "Manter acordado"
        case .magicLid: return "Tampa mágica"
        case .settings: return "Configurações"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house"
        case .junk: return "trash.circle"
        case .large: return "doc.badge.gearshape"
        case .duplicates: return "doc.on.doc"
        case .startup: return "power"
        case .lens: return "aqi.medium"
        case .disks: return "externaldrive"
        case .trash: return "trash"
        case .apps: return "square.grid.2x2"
        case .tuneUp: return "wrench.and.screwdriver"
        case .protection: return "lock.shield"
        case .openApps: return "macwindow.on.rectangle"
        case .powerSchedule: return "bolt.badge.clock"
        case .awake: return "cup.and.heat.waves"
        case .magicLid: return "macbook"
        case .settings: return "slider.horizontal.3"
        }
    }
}
