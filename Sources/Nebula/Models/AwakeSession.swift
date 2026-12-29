import Foundation

/// What happens to the screens while the Mac is kept awake.
enum AwakeScreenMode: String, CaseIterable, Identifiable {
    /// Every screen stays on.
    case allOn
    /// The MacBook's own screen goes dark, the external one stays on.
    case externalOnly
    /// Screens may turn off as usual; only the Mac itself stays awake.
    case mayTurnOff

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allOn: return L("Todas ligadas")
        case .externalOnly: return L("Só a externa")
        case .mayTurnOff: return L("Podem apagar")
        }
    }

    var detail: String {
        switch self {
        case .allOn: return L("Telas e Mac ficam acordados.")
        case .externalOnly: return L("A tela do Mac fica preta; a segunda tela e o Mac continuam ligados. Para trazer de volta, dê dois cliques na tela preta, ou clique nela e aperte Esc.")
        case .mayTurnOff: return L("Só o Mac fica acordado (downloads, renderizações…); as telas podem apagar.")
        }
    }

    var systemImage: String {
        switch self {
        case .allOn: return "display.2"
        case .externalOnly: return "rectangle.on.rectangle.slash"
        case .mayTurnOff: return "moon.zzz"
        }
    }

    /// "Só a externa" without a second screen would leave nothing to look at,
    /// so what actually happens then is "Todas ligadas".
    func effective(externalScreenAvailable: Bool) -> AwakeScreenMode {
        self == .externalOnly && !externalScreenAvailable ? .allOn : self
    }

    func statusText(externalScreenAvailable: Bool) -> String {
        let real = effective(externalScreenAvailable: externalScreenAvailable)
        return real == self ? title : L("\(real.title) (sem segunda tela)")
    }
}

/// One "Manter acordado" session. There is a single end date, in wall-clock
/// time, and everything that shows or acts on the session asks `isOver(at:)`
/// instead of trusting that a timer already fired: timers stand still while
/// the Mac sleeps.
struct AwakeSession: Equatable {
    /// What the user picked, so the screen can keep it highlighted.
    enum Choice: Equatable {
        case minutes(Int)
        case until
        case unlimited
        case process
    }

    var choice: Choice
    /// nil means "sem limite". With a `process`, this is only the most the
    /// session may last; the process usually ends it first.
    var endsAt: Date?
    var screenMode: AwakeScreenMode
    /// Why the session exists, when it wasn't the user pressing a button here.
    var label: String?
    /// "Acordado até terminar": the session is over when this ends.
    var process: WatchedProcess?

    /// Links carry the minutes, so they can be anything; a month is plenty.
    static let maxMinutes = 30 * 24 * 60

    /// `minutes == nil` means no limit. Zero or less is not a session.
    static func lasting(minutes: Int?, from now: Date, screenMode: AwakeScreenMode, label: String? = nil) -> AwakeSession? {
        guard let minutes else { return AwakeSession(choice: .unlimited, endsAt: nil, screenMode: screenMode, label: label) }
        guard minutes > 0 else { return nil }
        let clamped = min(minutes, maxMinutes)
        return AwakeSession(choice: .minutes(clamped), endsAt: now.addingTimeInterval(TimeInterval(clamped) * 60),
                            screenMode: screenMode, label: label)
    }

    /// nil when `end` has already passed.
    static func until(_ end: Date, from now: Date, screenMode: AwakeScreenMode, label: String? = nil) -> AwakeSession? {
        guard end > now else { return nil }
        return AwakeSession(choice: .until, endsAt: end, screenMode: screenMode, label: label)
    }

    /// `maxMinutes == nil` waits for as long as the process takes.
    static func waiting(for process: WatchedProcess, maxMinutes: Int?, from now: Date, screenMode: AwakeScreenMode) -> AwakeSession? {
        guard var session = lasting(minutes: maxMinutes, from: now, screenMode: screenMode, label: process.label) else { return nil }
        session.choice = .process
        session.process = process
        return session
    }

    /// Only about the clock; `ending(at:processRunning:)` is the whole rule.
    func isOver(at now: Date) -> Bool {
        endsAt.map { $0 <= now } ?? false
    }

    /// Why the session has to end now, or nil if it goes on. A process that
    /// is gone wins over the clock: after a long sleep both can be true, and
    /// "terminou" is what the user was waiting to hear.
    func ending(at now: Date, processRunning: Bool) -> AwakeEnding? {
        if process != nil && !processRunning { return .processEnded }
        return isOver(at: now) ? .timeUp : nil
    }

    func countdown(at now: Date) -> ClosedRange<Date>? {
        endsAt.flatMap { SharedStore.countdown(to: $0, from: now) }
    }

    /// The first Dormir/Desligar that happens before this session ends.
    /// A scheduled sleep goes ahead no matter who is holding the Mac awake.
    func interruption(rules: [PowerScheduleRule], skips: PowerSkipOptions, now: Date) -> (kind: PowerEventKind, date: Date)? {
        guard !isOver(at: now),
              let next = SharedStore.upcomingEvents(from: rules.filter { $0.kind != .wakeOrPowerOn }, skipping: skips, after: now).first
        else { return nil }
        if let endsAt, next.date >= endsAt { return nil }
        return next
    }

    /// Where "Terminar antes" ends the session, or nil if it's too late for that.
    static func endBefore(_ event: Date, now: Date) -> Date? {
        let end = event.addingTimeInterval(-60)
        return end > now ? end : nil
    }

    /// The next time the clock shows this hour and minute: today, or tomorrow
    /// if it already passed.
    static func nextOccurrence(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(24 * 3600)
    }
}

enum AwakeEnding: Equatable {
    case processEnded
    case timeUp
}

/// What a session waits for. The number alone isn't enough: macOS gives it
/// to another process later, so the start time goes along with it.
struct WatchedProcess: Hashable {
    let pid: pid_t
    let startedAt: Date
    /// "ffmpeg", "swift build", "Xcode". Never the raw command line.
    let name: String
    /// Apps are closed, commands finish.
    let isApp: Bool

    var label: String { L("até o \(name) \(isApp ? L("fechar") : L("terminar"))") }

    /// What to tell the user when the session ends by itself.
    func notice(for ending: AwakeEnding, at now: Date) -> String {
        switch ending {
        case .processEnded:
            return L("O \(name) \(isApp ? L("fechou") : L("terminou")), depois de \(Self.durationText(now.timeIntervalSince(startedAt))) rodando. O Mac já pode dormir.")
        case .timeUp:
            return L("O tempo máximo acabou e o \(name) ainda não \(isApp ? L("fechou") : L("terminou")). O Mac já pode dormir.")
        }
    }

    /// "40 s", "12 min", "1 h 05 min", "3 dias e 2 h"
    static func durationText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let minutes = total / 60, hours = minutes / 60, days = hours / 24
        if total < 60 { return "\(total) s" }
        if hours < 1 { return "\(minutes) min" }
        if days < 1 { return minutes % 60 == 0 ? "\(hours) h" : "\(hours) h \(String(format: "%02d", minutes % 60)) min" }
        let dayText = days == 1 ? L("1 dia") : L("\(days) dias")
        return hours % 24 == 0 ? dayText : L("\(dayText) e \(hours % 24) h")
    }
}

/// "E depois": what happens once the process ends.
enum AwakeAfter: String, CaseIterable, Identifiable {
    case nothing, screensOff, sleep

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nothing: return L("nada")
        case .screensOff: return L("apagar as telas")
        case .sleep: return L("dormir o Mac")
        }
    }

    /// Only after what the user waited for really ended. When the maximum
    /// time runs out the process is still working, and sleeping would stop it.
    func action(after ending: AwakeEnding) -> AwakeAfter {
        ending == .processEnded ? self : .nothing
    }
}

/// When a session has to give way to the battery.
struct LowBatteryRule: Equatable {
    var enabled = true
    var percent = 20

    static let choices = [10, 15, 20, 30, 40, 50]

    func shouldStop(_ battery: BatteryState?) -> Bool {
        guard enabled, let battery, battery.onBattery else { return false }
        return battery.percent <= percent
    }
}

struct BatteryState: Equatable {
    let percent: Int
    /// Running on the battery, not on the charger.
    let onBattery: Bool
}
