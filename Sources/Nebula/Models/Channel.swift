import Foundation

enum Channel: String, CaseIterable, Identifiable {
    case home, junk, large, duplicates, startup, lens, disks, trash, apps, tuneUp, protection, openApps, awake, powerSchedule, magicLid, audio, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return L("Início")
        case .junk: return L("Lixo do Sistema")
        case .large: return L("Grandes e Antigos")
        case .duplicates: return L("Duplicados")
        case .startup: return L("Itens de Login")
        case .lens: return L("Lupa de Espaço")
        case .disks: return L("Discos")
        case .trash: return L("Lixeira")
        case .apps: return L("Desinstalador")
        case .tuneUp: return "Tune-up"
        case .protection: return L("Bloqueios")
        case .openApps: return L("Apps abertos")
        case .powerSchedule: return L("Agendamento")
        case .awake: return L("Manter acordado")
        case .magicLid: return L("Tampa mágica")
        case .audio: return L("Áudio")
        case .settings: return L("Configurações")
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
        case .audio: return "headphones"
        case .settings: return "slider.horizontal.3"
        }
    }
}
