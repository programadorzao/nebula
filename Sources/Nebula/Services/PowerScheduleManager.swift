import Foundation
import WidgetKit

/// Power scheduling on top of `pmset`.
///
/// `pmset repeat` can hold only ONE power-on/power-off pair, so it can't
/// express "wake at 8:27 on weekdays AND 17:27 too". `pmset schedule` can
/// hold any number of one-time events though, but they run out. So saving
/// installs a small root LaunchDaemon (one admin prompt) that, every day and
/// at startup, cancels and re-creates the next 45 days of events from the
/// saved rules — the renewal needs no further prompts. What gets installed is
/// in PowerScripts.
@MainActor
final class PowerScheduleManager: ObservableObject {
    nonisolated static let owner = "local.nebula"
    /// One for the whole app: Manter acordado also reads and skips rules.
    static let shared = PowerScheduleManager()

    @Published var rules: [PowerScheduleRule] = [] { didSet { persist() } }
    /// Days the rules stay quiet, as edited on screen.
    @Published var skips = PowerSkipOptions() { didSet { persistSkips() } }
    @Published private(set) var systemEvents: [SystemPowerEvent] = []
    @Published private(set) var isApplying = false
    @Published private(set) var importedFromSystem = false
    @Published var lastError: String?
    @Published var lastSuccess: String?

    /// With the disk encrypted, a Mac that was off stops at the password
    /// screen when it turns on, before any of the services here can run.
    @Published private(set) var fileVaultOn = false

    private let defaultsKey = "power.rules.v1"
    private let skipsKey = "power.skips.v1"

    // MARK: - Derived views of the system state

    var repeatingEvents: [SystemPowerEvent] { systemEvents.filter { $0.repeatingDescription != nil } }
    var nebulaEvents: [SystemPowerEvent] {
        systemEvents.filter { $0.isNebula && $0.date != nil }.sorted { $0.date! < $1.date! }
    }

    // MARK: - Loading

    private init() {
        // Before anything can edit them: Manter acordado may change the
        // skipped days without Agendamento ever being opened.
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([PowerScheduleRule].self, from: data) {
            rules = saved
        }
        if let data = UserDefaults.standard.data(forKey: skipsKey),
           let saved = try? JSONDecoder().decode(PowerSkipOptions.self, from: data) {
            skips = saved.current()
        }
    }

    /// Reads what the Mac has; the rules themselves are already in memory.
    func load() {
        Task {
            systemEvents = await Self.readSystem()
            importFromSystem()
            fileVaultOn = await Task.detached { ShellRunner.run("/usr/bin/fdesetup", ["status"]).output.contains("FileVault is On") }.value
        }
    }

    private func importFromSystem() {
        // First time here with a schedule already set outside the app (e.g.
        // `pmset repeat` from Terminal): bring it in as editable rules so the
        // screen shows what the Mac is actually doing, instead of starting blank.
        if rules.isEmpty, !repeatingEvents.isEmpty {
            rules = repeatingEvents.compactMap(Self.rule(fromRepeating:))
            importedFromSystem = !rules.isEmpty
        }

        // Schedules saved before widgets existed: the Mac has Nebula events
        // but the widgets were never told which rules produced them.
        if !nebulaEvents.isEmpty && SharedStore.appliedRules().isEmpty {
            SharedStore.saveAppliedRules(PowerScripts.active(rules))
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func persistSkips() {
        if let data = try? JSONEncoder().encode(skips) {
            UserDefaults.standard.set(data, forKey: skipsKey)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    // MARK: - Reading the system

    nonisolated private static func readSystem() async -> [SystemPowerEvent] {
        await Task.detached { parse(ShellRunner.run("/usr/bin/pmset", ["-g", "sched"]).output) }.value
    }

    nonisolated static func parse(_ output: String) -> [SystemPowerEvent] {
        var events: [SystemPowerEvent] = []
        var inRepeating = false

        let repeatRegex = try! NSRegularExpression(pattern: #"^\s*(\w+)\s+at\s+(\d{1,2}:\d{2}\s*[AP]M)\s*(.*)$"#, options: [.caseInsensitive])
        let onceRegex = try! NSRegularExpression(pattern: #"\[\d+\]\s+(\w+)\s+at\s+(\d{2}/\d{2}/\d{4}\s+\d{2}:\d{2}:\d{2})(?:\s+by\s+'(.*)')?"#)
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "MM/dd/yyyy HH:mm:ss"

        for line in output.components(separatedBy: .newlines) {
            if line.contains("Repeating power events") { inRepeating = true; continue }
            if line.contains("Scheduled power events") { inRepeating = false; continue }
            let range = NSRange(line.startIndex..., in: line)

            if inRepeating, let m = repeatRegex.firstMatch(in: line, range: range),
               let kindRange = Range(m.range(at: 1), in: line),
               let timeRange = Range(m.range(at: 2), in: line),
               let daysRange = Range(m.range(at: 3), in: line) {
                let raw = String(line[kindRange])
                let time = String(line[timeRange])
                let days = String(line[daysRange]).trimmingCharacters(in: .whitespaces)
                events.append(SystemPowerEvent(
                    kind: PowerEventKind.fromSystemName(raw), rawKind: raw,
                    repeatingDescription: "\(time)|\(days)", date: nil, owner: nil, isNebula: false
                ))
            } else if !inRepeating, let m = onceRegex.firstMatch(in: line, range: range),
                      let kindRange = Range(m.range(at: 1), in: line),
                      let dateRange = Range(m.range(at: 2), in: line) {
                let raw = String(line[kindRange])
                let owner = Range(m.range(at: 3), in: line).map { String(line[$0]) }
                events.append(SystemPowerEvent(
                    kind: PowerEventKind.fromSystemName(raw), rawKind: raw,
                    repeatingDescription: nil, date: dateFormatter.date(from: String(line[dateRange])),
                    owner: owner, isNebula: owner == Self.owner
                ))
            }
        }
        return events
    }

    /// "8:27AM|weekdays only" → a rule. Day descriptions pmset prints are
    /// "weekdays only", "weekends only" or "every day"; anything else isn't
    /// guessed at — that event just isn't imported (it still shows in the list).
    private static func rule(fromRepeating event: SystemPowerEvent) -> PowerScheduleRule? {
        guard let kind = event.kind, let desc = event.repeatingDescription else { return nil }
        let parts = desc.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mma"
        guard let time = formatter.date(from: parts[0].replacingOccurrences(of: " ", with: "").uppercased()) else { return nil }
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)

        let days: Set<Weekday>
        switch parts[1].lowercased() {
        case let s where s.contains("weekdays"): days = Weekday.weekdays
        case let s where s.contains("weekends"): days = Weekday.weekend
        case let s where s.contains("every day"): days = Set(Weekday.allCases)
        default: return nil
        }
        return PowerScheduleRule(kind: kind, enabled: true, days: days, minutes: (c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    static func describeRepeating(_ event: SystemPowerEvent) -> (time: String, days: String) {
        let parts = (event.repeatingDescription ?? "").split(separator: "|", maxSplits: 1).map(String.init)
        let time = parts.first ?? ""
        let days: String
        switch (parts.count > 1 ? parts[1] : "").lowercased() {
        case let s where s.contains("weekdays"): days = L("dias úteis")
        case let s where s.contains("weekends"): days = L("fim de semana")
        case let s where s.contains("every day"): days = L("todos os dias")
        case let s: days = s
        }
        return (time, days)
    }

    // MARK: - Unsaved changes

    /// Bumped whenever what "Salvar" installs changes (v2 added the
    /// stay-awake-after-wake daemon; v3 runs it as the user, honours skipped
    /// dates and renews at startup), so schedules saved by an older build
    /// still offer a Salvar to pick up the new behavior.
    private static let applyVersion = 3
    private static let appliedVersionKey = "power.appliedVersion"
    /// Holidays are saved as dates, which run out. Ask for a new Salvar
    /// while there are still this many days left.
    private static let coverageMargin = 60

    /// Only rules that actually reach the system matter: toggling off and
    /// back on, or deleting a disabled rule, isn't a change worth a password.
    nonisolated static func signature(_ rules: [PowerScheduleRule]) -> [String] {
        PowerScripts.active(rules)
            .map { rule in
                let days = rule.days.map(\.rawValue).sorted().map(String.init).joined(separator: ",")
                return "\(rule.kind.rawValue)|\(rule.minutes)|\(days)"
            }
            .sorted()
    }

    /// The rules in the Mac came from an older Nebula.
    var needsUpgrade: Bool {
        !SharedStore.appliedRules().isEmpty && UserDefaults.standard.integer(forKey: Self.appliedVersionKey) < Self.applyVersion
    }

    var holidaysRunningOut: Bool {
        let applied = SharedStore.appliedSkips()
        guard applied.skipHolidays, skips.skipHolidays, let covered = applied.coveredUntil else { return false }
        return covered < CalendarDay.today.adding(days: Self.coverageMargin)
    }

    var hasUnsavedChanges: Bool {
        let current = Self.signature(rules)
        if current != Self.signature(SharedStore.appliedRules()) { return true }
        guard !current.isEmpty else { return false }
        // An old `pmset repeat` pair still active would be replaced on save.
        if !repeatingEvents.isEmpty { return true }
        if skips.current() != SharedStore.appliedSkips().current() { return true }
        return holidaysRunningOut || UserDefaults.standard.integer(forKey: Self.appliedVersionKey) < Self.applyVersion
    }

    var conflicts: [PowerRuleConflict] { PowerRuleConflict.find(in: rules) }

    // MARK: - Applying

    /// Puts what's on screen into the system. Asks for the admin password.
    func apply() {
        guard conflicts.isEmpty else { return }
        install(rules: rules, skips: skips)
    }

    /// Skips every rule on that day, starting from what the Mac already has:
    /// edits still unsaved in Agendamento don't get in along the way.
    func skipNow(_ day: CalendarDay) {
        var applied = SharedStore.appliedSkips().current()
        applied.skippedDays.insert(day)
        install(rules: SharedStore.appliedRules(), skips: applied) { [weak self] in
            self?.skips.skippedDays.insert(day)
        }
    }

    private func install(rules: [PowerScheduleRule], skips: PowerSkipOptions, onSuccess: @escaping () -> Void = {}) {
        guard !isApplying else { return }
        isApplying = true
        lastError = nil
        lastSuccess = nil

        let active = PowerScripts.active(rules)
        Task {
            defer { isApplying = false }
            let before = await Self.readSystem()
            let today = CalendarDay.today
            let command = PowerScripts.installCommand(rules: active, skips: skips, today: today,
                                                      cancelRepeating: before.contains { $0.repeatingDescription != nil })
            // The password dialog can stay open for minutes: never on the main thread.
            let result = await Task.detached { ShellRunner.runAsAdmin(command) }.value
            systemEvents = await Self.readSystem()

            if result.exitCode != 0 {
                // -128: the user closed the password dialog. Nothing ran.
                guard !result.output.contains("(-128)") else { return }
                let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                lastError = text.isEmpty ? L("O comando terminou com erro \(result.exitCode).") : text
                return
            }

            // A long pause legitimately leaves the system with no events.
            let next = SharedStore.upcomingEvents(from: active, skipping: skips).first
            let expectsEvents = next.map { $0.date < today.adding(days: PowerScripts.eventHorizon).date } ?? false
            if expectsEvents && nebulaEvents.isEmpty {
                lastError = L("O serviço foi instalado, mas nenhum evento apareceu no sistema.")
                return
            }

            var applied = skips.current(on: today)
            applied.coveredUntil = today.adding(days: PowerSkipOptions.horizon)
            SharedStore.saveAppliedRules(active)
            SharedStore.saveAppliedSkips(applied)
            UserDefaults.standard.set(Self.applyVersion, forKey: Self.appliedVersionKey)
            WidgetCenter.shared.reloadAllTimelines()
            onSuccess()
            lastSuccess = active.isEmpty
                ? L("Agendamento removido.")
                : L("Salvo. O Mac renova o agendamento sozinho, todo dia e quando liga.")
        }
    }
}
