import Foundation

/// What the menu bar item stands for right now. Decided apart from the views
/// so `--check menubar` can cover it.
enum MenuBarStatus: Equatable {
    case idle
    /// nil means "sem limite".
    case awake(until: Date?)
    /// The minutes after a scheduled wake, held by the wake service.
    case scheduledWake(until: Date)
    case locked(Set<LockComponent>)

    /// A lock comes first: it is what changes how the Mac responds.
    static func current(session: AwakeSession?, scheduledWake: ScheduledWake?, locked: Set<LockComponent>, now: Date) -> MenuBarStatus {
        if !locked.isEmpty { return .locked(locked) }
        if let session, !session.isOver(at: now) { return .awake(until: session.endsAt) }
        if let scheduledWake { return .scheduledWake(until: scheduledWake.endsAt) }
        return .idle
    }

    var systemImage: String {
        switch self {
        case .idle: return "sparkles"
        case .awake, .scheduledWake: return "cup.and.heat.waves.fill"
        case .locked: return "lock.fill"
        }
    }

    /// Read by VoiceOver; the bar itself only shows the icon.
    func title(now: Date, calendar: Calendar = .current) -> String {
        switch self {
        case .idle: return "Nebula"
        case .awake(nil): return "Nebula: Mac acordado, sem limite"
        case .awake(let end?): return "Nebula: Mac acordado até \(ShortWhen.text(end, now: now, calendar: calendar))"
        case .scheduledWake(let end): return "Nebula: \(Self.scheduledText(end, now: now, calendar: calendar))"
        case .locked(let parts): return "Nebula: \(LockPlan.title(parts))"
        }
    }

    static func scheduledText(_ end: Date, now: Date, calendar: Calendar = .current) -> String {
        // The process can outlive its own timeout if the Mac slept meanwhile.
        end > now ? "acordado pelo agendamento até \(ShortWhen.text(end, now: now, calendar: calendar))" : "acordado pelo agendamento"
    }
}

/// "14:30", "amanhã às 07:00", "sex. 02/01 às 07:00".
enum ShortWhen {
    static func text(_ date: Date, now: Date, calendar: Calendar = .current, sayToday: Bool = false) -> String {
        let time = format(date, "HH:mm", calendar)
        if calendar.isDate(date, inSameDayAs: now) { return sayToday ? "hoje às \(time)" : time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "amanhã às \(time)"
        }
        return "\(format(date, "EEE dd/MM", calendar)) às \(time)"
    }

    private static func format(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }
}
