import AppKit
import Carbon

/// Quitting ends a keep-awake session and any lock, so it asks first. A
/// logout, restart or shutdown never waits for that question.
@MainActor
final class QuitGuard {
    static let shared = QuitGuard()

    private var asking = false
    private var confirmed = false
    private var systemIsLeaving = false

    private init() {}

    func start() {
        // AppKit posts this on receiving a logout's quit event, right before
        // asking whether to terminate. The event itself says it too (see
        // `isSystemLeaving`); either one is enough.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemIsLeaving = true }
        }
    }

    func shouldTerminate() -> NSApplication.TerminateReply {
        let event = NSAppleEventManager.shared().currentAppleEvent
        switch Self.decide(systemIsLeaving: systemIsLeaving || Self.isSystemLeaving(event), confirmed: confirmed,
                           asking: asking, question: currentQuestion()) {
        case .quit:
            return .terminateNow
        case .stay:
            return .terminateCancel
        case .ask(let question):
            // Asked after answering "not now", never from inside this call:
            // while it is waiting, AppKit doesn't deliver a second quit, and
            // a logout would get stuck behind the alert. Through the run
            // loop, not DispatchQueue.main, which would stand still for as
            // long as the alert is open (the locks' ways out go through it).
            asking = true
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { self.ask(question) }
            }
            return .terminateCancel
        }
    }

    private func currentQuestion() -> QuitQuestion? {
        QuitQuestion.about(session: AwakeController.shared.session, locked: ProtectionCenter.shared.active, now: Date())
    }

    private func ask(_ question: QuitQuestion) {
        let alert = NSAlert()
        alert.messageText = question.title
        alert.informativeText = question.detail
        alert.addButton(withTitle: L("Sair"))
        alert.addButton(withTitle: L("Cancelar")).keyEquivalent = "\u{1b}"
        // Lets a logout go through while the question is on screen.
        alert.window.preventsApplicationTerminationWhenModal = false
        if ProtectionCenter.shared.isLocked {
            // The lock's panel and dark windows sit at .screenSaver.
            alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        }
        NSApp.activate()
        let answer = alert.runModal()
        asking = false
        guard answer == .alertFirstButtonReturn else { return }
        confirmed = true
        NSApp.terminate(nil)
    }

    // MARK: - Decisions

    enum Decision: Equatable {
        case quit, stay
        case ask(QuitQuestion)
    }

    nonisolated static func decide(systemIsLeaving: Bool, confirmed: Bool, asking: Bool, question: QuitQuestion?) -> Decision {
        if systemIsLeaving || confirmed { return .quit }
        guard let question else { return .quit }
        return asking ? .stay : .ask(question)
    }

    /// A quit sent by a logout, restart or shutdown carries a reason
    /// (`kAEQuitReason`, AERegistry.h). ⌘Q, the menu and the Dock don't. Any
    /// reason counts, known or not: the mistake to avoid is holding a logout.
    nonisolated static func isSystemLeaving(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication) else { return false }
        let key = AEKeyword(kAEQuitReason)
        return event.attributeDescriptor(forKeyword: key) != nil || event.paramDescriptor(forKeyword: key) != nil
    }
}

struct QuitQuestion: Equatable {
    let title: String
    let detail: String

    /// nil when quitting stops nothing. The minutes after a scheduled wake
    /// don't count: they belong to the wake service and go on without the app.
    static func about(session: AwakeSession?, locked: Set<LockComponent>, now: Date, calendar: Calendar = .current) -> QuitQuestion? {
        var stops: [String] = []
        if let session, !session.isOver(at: now) {
            let limit = session.endsAt.map { L("ia até \(ShortWhen.text($0, now: now, calendar: calendar))") } ?? L("estava sem limite")
            stops.append(L("O Manter acordado para (\(limit)) e o Mac volta a dormir normalmente."))
        }
        if !locked.isEmpty {
            stops.append(L("O bloqueio termina (\(LockPlan.title(locked))) e tudo volta a funcionar."))
        }
        guard !stops.isEmpty else { return nil }
        return QuitQuestion(title: L("Sair do Nebula?"), detail: stops.joined(separator: "\n\n"))
    }
}
