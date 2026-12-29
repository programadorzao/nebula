import Foundation

/// Event types `pmset` can schedule that make sense as a rule. (`restart` is
/// not one of them — pmset's own manual lists only sleep, wake, poweron,
/// shutdown and wakeorpoweron.)
enum PowerEventKind: String, CaseIterable, Identifiable, Codable {
    case wakeOrPowerOn, sleepNow, shutdown
    var id: String { rawValue }

    var pmsetKeyword: String {
        switch self {
        case .wakeOrPowerOn: return "wakeorpoweron"
        case .sleepNow: return "sleep"
        case .shutdown: return "shutdown"
        }
    }

    var title: String {
        switch self {
        case .wakeOrPowerOn: return L("Ligar/Acordar")
        case .sleepNow: return L("Dormir")
        case .shutdown: return L("Desligar", in: "agenda")
        }
    }

    var subtitle: String {
        switch self {
        case .wakeOrPowerOn: return L("Liga ou acorda e deixa a tela acesa por 15 min.")
        case .sleepNow: return L("Coloca o Mac pra dormir, sem desligar de verdade.")
        case .shutdown: return L("Desliga o Mac por completo.")
        }
    }

    var systemImage: String {
        switch self {
        case .wakeOrPowerOn: return "sunrise"
        case .sleepNow: return "moon.zzz.fill"
        case .shutdown: return "power"
        }
    }

    /// Maps what `pmset -g sched` prints back to a kind (it says
    /// "wakepoweron" where the command takes "wakeorpoweron").
    static func fromSystemName(_ name: String) -> PowerEventKind? {
        switch name.lowercased() {
        case "wakepoweron", "wakeorpoweron", "wake", "poweron": return .wakeOrPowerOn
        case "sleep": return .sleepNow
        case "shutdown": return .shutdown
        default: return nil
        }
    }
}

enum Weekday: Int, CaseIterable, Identifiable, Codable {
    case monday, tuesday, wednesday, thursday, friday, saturday, sunday
    var id: Int { rawValue }

    var pmsetLetter: String {
        switch self {
        case .monday: return "M"
        case .tuesday: return "T"
        case .wednesday: return "W"
        case .thursday: return "R"
        case .friday: return "F"
        case .saturday: return "S"
        case .sunday: return "U"
        }
    }

    /// launchd counts from Sunday = 0 to Saturday = 6.
    var launchdNumber: Int { self == .sunday ? 0 : rawValue + 1 }

    /// English writes it with a capital even in the middle of a sentence.
    var titleInSentence: String { Language.current == .portuguese ? fullTitle.lowercased() : fullTitle }

    /// The day's initial: "S" of Segunda, "M" of Monday.
    var shortTitle: String { String(fullTitle.prefix(1)) }

    var fullTitle: String {
        switch self {
        case .monday: return L("Segunda")
        case .tuesday: return L("Terça")
        case .wednesday: return L("Quarta")
        case .thursday: return L("Quinta")
        case .friday: return L("Sexta")
        case .saturday: return L("Sábado")
        case .sunday: return L("Domingo")
        }
    }

    /// `Calendar`'s weekday numbering: 1 = Sunday … 7 = Saturday.
    init(calendarWeekday: Int) {
        switch calendarWeekday {
        case 1: self = .sunday
        case 2: self = .monday
        case 3: self = .tuesday
        case 4: self = .wednesday
        case 5: self = .thursday
        case 6: self = .friday
        default: self = .saturday
        }
    }

    static let weekdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    static let weekend: Set<Weekday> = [.saturday, .sunday]

    static func summary(_ days: Set<Weekday>) -> String {
        if days.count == 7 { return L("todos os dias") }
        if days == weekdays { return L("dias úteis") }
        if days == weekend { return L("fim de semana") }
        return Weekday.allCases.filter { days.contains($0) }.map { String($0.fullTitle.prefix(3)) }.joined(separator: ", ")
    }
}

/// One user rule. Unlike `pmset repeat` (a single power-on/power-off pair),
/// there can be any number of these, including several of the same kind —
/// the manager expands them into one-time `pmset schedule` events.
struct PowerScheduleRule: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: PowerEventKind = .wakeOrPowerOn
    var enabled = true
    var days: Set<Weekday> = Weekday.weekdays
    var minutes: Int = 9 * 60

    var time: Date {
        get { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() }
        set {
            let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
    }

    var timeText: String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
}

/// Two enabled rules that can't both be honoured, or that say the same thing twice.
struct PowerRuleConflict: Identifiable, Equatable {
    let first: UUID
    let second: UUID
    let message: String
    var id: String { "\(first)-\(second)" }

    /// A pair clashes when it shares a day and a minute but asks for
    /// different things, or when it is the same rule written twice.
    static func find(in rules: [PowerScheduleRule]) -> [PowerRuleConflict] {
        let active = rules.filter { $0.enabled && !$0.days.isEmpty }
        var found: [PowerRuleConflict] = []
        for (i, a) in active.enumerated() {
            for b in active.dropFirst(i + 1) where a.minutes == b.minutes {
                if a.kind == b.kind {
                    guard a.days == b.days else { continue }
                    found.append(PowerRuleConflict(first: a.id, second: b.id,
                        message: L("A regra \(a.kind.title) às \(a.timeText) (\(Weekday.summary(a.days))) está repetida.")))
                } else {
                    let shared = a.days.intersection(b.days)
                    guard !shared.isEmpty else { continue }
                    found.append(PowerRuleConflict(first: a.id, second: b.id,
                        message: L("\(a.kind.title) e \(b.kind.title) estão no mesmo horário: \(a.timeText) (\(Weekday.summary(shared))).")))
                }
            }
        }
        return found
    }
}

// MARK: - Days the rules don't run

/// A date without a time, written "yyyy-MM-dd" in the file the root scripts read.
struct CalendarDay: Hashable, Codable, Comparable {
    let year: Int
    let month: Int
    let day: Int

    /// Always Gregorian, whatever calendar the user picked: it has to match
    /// what `/bin/date` prints.
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(_ date: Date) {
        let c = Self.calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    static var today: CalendarDay { CalendarDay(Date()) }

    /// Noon, so a daylight-saving jump can never push it to another day.
    var date: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    var text: String { String(format: "%04d-%02d-%02d", year, month, day) }

    func adding(days: Int) -> CalendarDay {
        CalendarDay(Self.calendar.date(byAdding: .day, value: days, to: date) ?? date)
    }

    static func < (a: CalendarDay, b: CalendarDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}

/// Brazil's national holidays. Carnaval and Corpus Christi are not among
/// them: they are optional days off, decided by each state, city or company.
enum BrazilianHolidays {
    static func inYear(_ year: Int) -> [(day: CalendarDay, name: String)] {
        let fixed: [(Int, Int, String)] = [
            (1, 1, L("Confraternização Universal")),
            (4, 21, L("Tiradentes")),
            (5, 1, L("Dia do Trabalho")),
            (9, 7, L("Independência")),
            (10, 12, L("Nossa Senhora Aparecida")),
            (11, 2, L("Finados")),
            (11, 15, L("Proclamação da República")),
            (11, 20, L("Consciência Negra")),
            (12, 25, L("Natal")),
        ]
        var days = fixed.map { (day: CalendarDay(year: year, month: $0.0, day: $0.1), name: $0.2) }
        days.append((easter(year).adding(days: -2), L("Sexta-feira Santa")))
        return days.sorted { $0.day < $1.day }
    }

    static func between(_ first: CalendarDay, and last: CalendarDay) -> [(day: CalendarDay, name: String)] {
        guard first <= last else { return [] }
        return (first.year...last.year).flatMap(inYear).filter { $0.day >= first && $0.day <= last }
    }

    /// Easter Sunday in the Gregorian calendar (Meeus/Jones/Butcher).
    static func easter(_ year: Int) -> CalendarDay {
        let a = year % 19, b = year / 100, c = year % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let n = h + l - 7 * m + 114
        return CalendarDay(year: year, month: n / 31, day: n % 31 + 1)
    }
}

/// Everything that makes the rules stay quiet on some days. A skipped day
/// skips every rule: the file the root scripts read is just a list of dates.
struct PowerSkipOptions: Codable, Equatable {
    /// Last day of the pause, included.
    var pausedUntil: CalendarDay?
    var skipHolidays = false
    var skippedDays: Set<CalendarDay> = []
    /// Only on the applied copy: the last date written for the daemon, which
    /// can't work out holidays by itself.
    var coveredUntil: CalendarDay?

    /// How far ahead the dates are written.
    static let horizon = 400

    /// Past dates dropped, so yesterday's skip is not an unsaved change.
    func current(on today: CalendarDay = .today) -> PowerSkipOptions {
        PowerSkipOptions(
            pausedUntil: pausedUntil.flatMap { $0 >= today ? $0 : nil },
            skipHolidays: skipHolidays,
            skippedDays: skippedDays.filter { $0 >= today }
        )
    }

    func skips(_ day: CalendarDay, today: CalendarDay = .today) -> Bool {
        if let pausedUntil, day >= today, day <= pausedUntil { return true }
        if skippedDays.contains(day) { return true }
        return skipHolidays && BrazilianHolidays.inYear(day.year).contains { $0.day == day }
    }

    /// The dates to write to disk, in order.
    func dates(from today: CalendarDay = .today) -> [CalendarDay] {
        let last = today.adding(days: Self.horizon)
        var days = Set(skippedDays.filter { $0 >= today && $0 <= last })
        if skipHolidays { days.formUnion(BrazilianHolidays.between(today, and: last).map(\.day)) }
        if let pausedUntil {
            var day = today
            while day <= min(pausedUntil, last) {
                days.insert(day)
                day = day.adding(days: 1)
            }
        }
        return days.sorted()
    }
}

/// What the system currently has, as read back from `pmset -g sched`.
struct SystemPowerEvent: Identifiable {
    let id = UUID()
    let kind: PowerEventKind?
    let rawKind: String
    /// Repeating events carry a time of day + day description; one-time events carry a date.
    let repeatingDescription: String?
    let date: Date?
    let owner: String?
    let isNebula: Bool
}
