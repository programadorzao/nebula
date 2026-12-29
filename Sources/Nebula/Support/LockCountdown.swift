import Foundation

/// The clock of a lock. There is a single wall-clock end date, and both the
/// text on screen and the actual unlock read it from here, so they can never
/// disagree.
enum LockCountdown {
    /// "Desbloqueia sozinho em 00:42" with an end date, "Bloqueado há 00:42"
    /// without one.
    static func status(lockedAt: Date, endsAt: Date?, now: Date) -> String {
        let text = clock(lockedAt: lockedAt, endsAt: endsAt, now: now)
        return endsAt == nil ? L("Bloqueado há \(text)") : L("Desbloqueia sozinho em \(text)")
    }

    static func clock(lockedAt: Date, endsAt: Date?, now: Date) -> String {
        // Rounded up while counting down: "00:00" only shows when it's over.
        let seconds = endsAt.map { $0.timeIntervalSince(now).rounded(.up) } ?? now.timeIntervalSince(lockedAt)
        let whole = Int(max(0, seconds))
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }

    /// `setAt` is when `endsAt` was decided. If the Mac's clock was moved to
    /// before that, the end date no longer means anything (it could be hours
    /// away), so the lock is over too.
    static func isOver(endsAt: Date?, setAt: Date, now: Date) -> Bool {
        guard let endsAt else { return false }
        return now >= endsAt || now < setAt.addingTimeInterval(-5)
    }
}

/// The rules of a lock, without touching the keyboard, mouse or screen, so
/// they can be checked by `--check locks`.
enum LockPlan {
    static let secondsRange: ClosedRange<Double> = 15...300
    static let defaultSeconds: Double = 60

    static func validSeconds(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return defaultSeconds }
        return min(secondsRange.upperBound, max(secondsRange.lowerBound, value))
    }

    // MARK: End date

    /// Whether this combination may not run without a time limit, whatever
    /// the saved preference says. With keyboard and mouse both gone the only
    /// other way out is remembering a chord; with the mouse gone and secure
    /// input on, the chord may not reach us either.
    static func needsTimeLimit(_ components: Set<LockComponent>, secureInput: Bool) -> Bool {
        components.contains(.mouse) && (components.contains(.keyboard) || secureInput)
    }

    /// The one end date shared by everything locked. Adding a component to a
    /// running lock restarts the full time for all of them; a limit that was
    /// already running is never dropped.
    static func endDate(components: Set<LockComponent>, autoUnlock: Bool, seconds: Double,
                        secureInput: Bool, current: Date?, now: Date) -> Date? {
        guard autoUnlock || needsTimeLimit(components, secureInput: secureInput) else { return current }
        return now.addingTimeInterval(validSeconds(seconds))
    }

    // MARK: Before locking

    static func refusal(adding: Set<LockComponent>, hasPermission: Bool, secureInput: Bool) -> LockNotice? {
        if !hasPermission, adding.contains(.keyboard) || adding.contains(.mouse) { return .missingPermission }
        if secureInput, adding.contains(.keyboard) { return .secureInput }
        return nil
    }

    // MARK: Starting

    /// What has to be started, in order. The way out always comes before
    /// anything that takes input away.
    static func steps(active: Set<LockComponent>, adding: Set<LockComponent>) -> [LockStep] {
        let all = active.union(adding)
        var steps: [LockStep] = []
        if adding.contains(.keyboard) {
            steps.append(.keyboard)   // the blocking tap also listens for the combo
        } else if adding.contains(.mouse), !all.contains(.keyboard) {
            steps.append(.exitShortcut)
        }
        if adding.contains(.screen) { steps.append(.screen) }
        if adding.contains(.mouse) { steps.append(.mouse) }
        return steps
    }

    /// Runs the steps; on the first failure undoes everything and returns it.
    static func run(_ steps: [LockStep], start: (LockStep) -> Bool, undo: () -> Void) -> LockStep? {
        for step in steps where !start(step) {
            undo()
            return step
        }
        return nil
    }

    // MARK: What the screen says

    /// The button is only offered where a click can reach it.
    static func offersButton(_ components: Set<LockComponent>) -> Bool { !components.contains(.mouse) }

    static func exitText(_ components: Set<LockComponent>, hasTimeLimit: Bool) -> String {
        let combo = "⌃⌥⌘Esc (Control + Option + Command + Esc)"
        let wait = hasTimeLimit ? L(", ou espere o tempo acabar") : ""
        return offersButton(components)
            ? L("Para sair, clique em Desbloquear ou aperte \(combo)\(wait).")
            : L("O mouse está bloqueado. Para sair, aperte \(combo)\(wait).")
    }

    static func title(_ components: Set<LockComponent>) -> String {
        let names = [(LockComponent.keyboard, L("Teclado")), (.mouse, L("Mouse")), (.screen, L("Tela"))]
            .filter { components.contains($0.0) }.map(\.1)
        switch names.count {
        case 0: return L("Bloqueado")
        case 1: return names[0] + (components.contains(.screen) ? L(" bloqueada") : L(" bloqueado"))
        default: return names.joined(separator: " + ") + L(" bloqueados")
        }
    }

    static var secureInputWarning: String { L("Um campo de senha está ativo em algum app: as teclas podem passar e o atalho pode não responder.") }
}

enum LockStep: Equatable {
    case keyboard, mouse, screen
    /// Listening for ⌃⌥⌘Esc while the keyboard keeps working.
    case exitShortcut

    var title: String {
        switch self {
        case .keyboard: return L("o bloqueio do teclado")
        case .mouse: return L("o bloqueio do mouse")
        case .screen: return L("a tela preta")
        case .exitShortcut: return L("o atalho de saída ⌃⌥⌘Esc")
        }
    }
}

/// Why nothing is locked, shown on the Bloqueios screen.
enum LockNotice: Equatable {
    case missingPermission
    case secureInput
    case failed(LockStep)
    case permissionLost

    var title: String {
        switch self {
        case .missingPermission: return L("Falta a permissão de Acessibilidade")
        case .secureInput: return L("O teclado não pode ser bloqueado agora")
        case .failed: return L("O bloqueio não começou")
        case .permissionLost: return L("O bloqueio foi encerrado")
        }
    }

    var detail: String {
        switch self {
        case .missingPermission:
            return L("Sem ela, o macOS não deixa bloquear o teclado nem o mouse. Nada foi bloqueado.")
        case .secureInput:
            return L("Um campo de senha está ativo em algum app, e o macOS manda essas teclas direto para ele. Feche o campo de senha e tente de novo. No Terminal, confira se \"Entrada Segura do Teclado\" está desligada.")
        case .failed(let step):
            return L("Não deu para iniciar \(step.title), então tudo foi desfeito e nada ficou bloqueado. Confira a permissão de Acessibilidade; se ela já estiver ligada, desligue e ligue de novo.")
        case .permissionLost:
            return L("A permissão de Acessibilidade foi retirada durante o bloqueio, então tudo foi liberado.")
        }
    }
}
