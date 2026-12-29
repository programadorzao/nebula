import Foundation

/// What the app shares with its widgets, through the App Group container
/// (`<team>.local.nebula`, team-prefixed so it needs no provisioning
/// profile). The widget extension is sandboxed and can't run `pmset` or read
/// the app's own defaults, so anything it shows that isn't computable inside
/// the sandbox has to be written here by the app.
///
/// Compiled into both the app and the widget extension — Foundation only.
enum SharedStore {
    /// Written into both Info.plists by `Scripts/build-app.sh`, because the
    /// prefix is the Apple team of whoever builds. `swift run` has none.
    static let suiteName = Bundle.main.object(forInfoDictionaryKey: "NebulaAppGroup") as? String ?? "local.nebula.dev"
    /// Only `--render` changes this, so drawing the screens never touches
    /// what the installed app and its widgets are showing.
    static var suiteInUse = suiteName
    private static var defaults: UserDefaults? { UserDefaults(suiteName: suiteInUse) }

    private enum Key {
        static let accent = "accentRGBA"
        static let language = "language"
        static let rules = "appliedPowerRules"
        static let skips = "appliedPowerSkips"
        static let awakeActive = "awakeActive"
        static let awakeEndsAt = "awakeEndsAt"
        static let linkCode = "linkCode"
        static let audioBoard = "audioBoard"
        static let audioRequest = "audioRequest"
        static let accessibilityMissing = "accessibilityMissing"
    }

    // MARK: Manter acordado

    /// The assertion itself lives in the app; the widget only mirrors it.
    static func saveAwake(active: Bool, endsAt: Date?) {
        defaults?.set(active, forKey: Key.awakeActive)
        defaults?.set(endsAt?.timeIntervalSince1970 ?? 0, forKey: Key.awakeEndsAt)
    }

    static func awakeState() -> (active: Bool, endsAt: Date?) {
        let active = defaults?.bool(forKey: Key.awakeActive) ?? false
        let stamp = defaults?.double(forKey: Key.awakeEndsAt) ?? 0
        let endsAt = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        // A timed session that already ran out is over, even if the app
        // wasn't around to say so.
        if active, let endsAt, endsAt <= Date() { return (false, nil) }
        return (active, endsAt)
    }

    // MARK: Áudio

    static func saveAudioBoard(_ board: AudioBoard) {
        if let data = try? JSONEncoder().encode(board) { defaults?.set(data, forKey: Key.audioBoard) }
    }

    static func audioBoard() -> AudioBoard? {
        defaults?.data(forKey: Key.audioBoard).flatMap { try? JSONDecoder().decode(AudioBoard.self, from: $0) }
    }

    static func saveAudioRequest(_ request: AudioRequest?) {
        defaults?.set(request.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.audioRequest)
    }

    static func audioRequest() -> AudioRequest? {
        defaults?.data(forKey: Key.audioRequest).flatMap { try? JSONDecoder().decode(AudioRequest.self, from: $0) }
    }

    // MARK: Links nebula://

    /// Any app or web page can open a nebula:// link, so the ones that lock
    /// the Mac or keep it awake carry a secret only the app and its widgets
    /// can read. nil (no store, or not created yet) means nothing is
    /// authorised.
    static func linkCode() -> String? { defaults?.string(forKey: Key.linkCode) }

    /// Called by the app only. True when the code was created just now.
    static func createLinkCodeIfNeeded() -> Bool {
        guard let defaults, !isUsableLinkCode(linkCode()) else { return false }
        defaults.set(newLinkCode(), forKey: Key.linkCode)
        return true
    }

    static func newLinkCode() -> String {
        var random = SystemRandomNumberGenerator() // cryptographically secure
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &random)) }.joined()
    }

    static func isUsableLinkCode(_ code: String?) -> Bool { (code?.utf8.count ?? 0) == 64 }

    /// `path` is host and path, like "lock/all". Without a code the link
    /// still opens the right screen.
    static func linkURL(_ path: String, code: String? = linkCode()) -> URL {
        let query = isUsableLinkCode(code) ? "?c=\(code!)" : ""
        return URL(string: "nebula://\(path)\(query)") ?? URL(string: "nebula://open/home")!
    }

    /// Looks at every byte whatever the outcome, so the time it takes says
    /// nothing about how much of a guess was right.
    static func isAuthorised(_ given: String?, expected: String?) -> Bool {
        guard let given, let expected, isUsableLinkCode(expected) else { return false }
        let a = Array(given.utf8), b = Array(expected.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// Whether the app saw that Acessibilidade is missing, for the lock widget.
    static func saveAccessibilityMissing(_ missing: Bool) {
        defaults?.set(missing, forKey: Key.accessibilityMissing)
    }

    static func accessibilityMissing() -> Bool { defaults?.bool(forKey: Key.accessibilityMissing) ?? false }

    /// The range for a countdown to `end`, or nil once it has passed:
    /// `now...end` traps when `end` is behind `now`.
    static func countdown(to end: Date, from now: Date = Date()) -> ClosedRange<Date>? {
        end > now ? now...end : nil
    }

    // MARK: Theme

    static func saveLanguage(_ language: Language) {
        defaults?.set(language.rawValue, forKey: Key.language)
    }

    /// The widgets are another process, with settings of their own: they use
    /// what the app is using, and follow the Mac until it has said so.
    static func useSavedLanguage() { Language.current = savedLanguage() ?? .preferred() }

    static func savedLanguage() -> Language? {
        defaults?.string(forKey: Key.language).flatMap(Language.init(rawValue:))
    }

    static func saveAccent(_ rgba: [Double]) {
        defaults?.set(rgba, forKey: Key.accent)
    }

    static func accentRGBA() -> [Double]? {
        guard let parts = defaults?.array(forKey: Key.accent) as? [Double], parts.count == 4 else { return nil }
        return parts
    }

    // MARK: Power schedule

    /// The rules as last *applied* to the system (not the unsaved edits on
    /// screen), so the widget never claims an event the Mac doesn't have.
    static func saveAppliedRules(_ rules: [PowerScheduleRule]) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        defaults?.set(data, forKey: Key.rules)
    }

    static func appliedRules() -> [PowerScheduleRule] {
        guard let data = defaults?.data(forKey: Key.rules),
              let rules = try? JSONDecoder().decode([PowerScheduleRule].self, from: data) else { return [] }
        return rules
    }

    /// Days the applied rules don't run. Its own key, so what older versions
    /// stored keeps decoding.
    static func saveAppliedSkips(_ skips: PowerSkipOptions) {
        guard let data = try? JSONEncoder().encode(skips) else { return }
        defaults?.set(data, forKey: Key.skips)
    }

    static func appliedSkips() -> PowerSkipOptions {
        guard let data = defaults?.data(forKey: Key.skips),
              let skips = try? JSONDecoder().decode(PowerSkipOptions.self, from: data) else { return PowerSkipOptions() }
        return skips
    }

    /// The next `count` occurrences the rules produce, soonest first. Looks
    /// past a long pause, but no further than the dates the Mac has saved.
    static func upcomingEvents(from rules: [PowerScheduleRule], skipping skips: PowerSkipOptions = PowerSkipOptions(),
                               after now: Date = Date(), count: Int = 1) -> [(kind: PowerEventKind, date: Date)] {
        let calendar = Calendar.current
        let active = rules.filter { $0.enabled && !$0.days.isEmpty }
        guard !active.isEmpty else { return [] }
        let today = CalendarDay(now)
        var result: [(kind: PowerEventKind, date: Date)] = []
        for offset in 0...PowerSkipOptions.horizon {
            // Days come in order, so once there are enough no later day can win.
            if result.count >= count { break }
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  !skips.skips(CalendarDay(day), today: today) else { continue }
            let weekday = Weekday(calendarWeekday: calendar.component(.weekday, from: day))
            for rule in active where rule.days.contains(weekday) {
                guard let when = calendar.date(bySettingHour: rule.minutes / 60, minute: rule.minutes % 60, second: 0, of: day),
                      when > now else { continue }
                result.append((rule.kind, when))
            }
        }
        return Array(result.sorted { $0.date < $1.date }.prefix(count))
    }
}
