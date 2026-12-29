import Foundation
import ServiceManagement

/// "Abrir ao iniciar o Mac". macOS keeps the real answer (the user can also
/// change it in Ajustes), so nothing is stored here: it is read again
/// whenever it is shown.
@MainActor
final class LoginItem: ObservableObject {
    static let shared = LoginItem()

    enum State: Equatable {
        case off, on
        /// Registered, but turned off in Ajustes > Itens de Início.
        case needsApproval

        /// `.notFound` counts as off: macOS also answers that for an app that
        /// was never registered. If something is really wrong, turning it on
        /// fails and says why.
        init(_ status: SMAppService.Status) {
            switch status {
            case .enabled: self = .on
            case .requiresApproval: self = .needsApproval
            default: self = .off
            }
        }

        var isRegistered: Bool { self != .off }
    }

    @Published private(set) var state: State = .off
    @Published private(set) var problem: String?

    private init() {}

    func refresh() {
        let now = State(SMAppService.mainApp.status)
        if now != state { state = now; problem = nil }
    }

    func set(_ on: Bool) {
        var failure: String?
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { failure = error.localizedDescription }
        state = State(SMAppService.mainApp.status)
        problem = Self.problem(wanted: on, state: state, failure: failure)
    }

    func openSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// Registering what waits for approval, or removing what is already gone,
    /// "fails" too; only the state it ends in matters.
    nonisolated static func problem(wanted: Bool, state: State, failure: String?) -> String? {
        guard state.isRegistered != wanted else { return nil }
        let action = wanted ? L("ligar") : L("desligar")
        return L("O macOS não deixou \(action) isto.") + (failure.map { " \($0)" } ?? "")
    }
}
