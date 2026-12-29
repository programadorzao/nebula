import WidgetKit
import SwiftUI
import AppKit
import AppIntents

// Built by Scripts/build-app.sh with swiftc (not SwiftPM) into
// Nebula.app/Contents/PlugIns/NebulaWidgets.appex, together with
// SharedStore.swift, PowerSchedule.swift and LockMode.swift from the app.
// Runs sandboxed: it can read the startup volume's capacity, but anything
// else (applied power rules, theme color) comes from the App Group via
// SharedStore. Taps open the app through nebula:// links;
// the ones that lock or keep awake come from SharedStore.linkURL, which adds
// the code the app asks for. The audio ones use real buttons instead, so
// switching never brings the app to the front.

// MARK: - Theme (mirrors the app's accent through the App Group)

enum WidgetTheme {
    static var accent: Color {
        if let c = SharedStore.accentRGBA() {
            return Color(red: c[0], green: c[1], blue: c[2])
        }
        return Color(red: 0x77 / 255, green: 0x24 / 255, blue: 0xFD / 255)
    }

    /// Readable on white whatever the accent.
    static var accentText: Color { adjust(accent, hue: 0, brightness: -0.35) }

    static var background: LinearGradient {
        LinearGradient(colors: [adjust(accent, hue: 0, brightness: -0.5), adjust(accent, hue: 0, brightness: -0.1)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Same neighbouring-hue scheme as the app's Agendamento screen.
    static func tint(for kind: PowerEventKind) -> Color {
        switch kind {
        case .wakeOrPowerOn: return adjust(accent, hue: 0.07, brightness: 0.12)
        case .sleepNow: return adjust(accent, hue: -0.09, brightness: -0.05)
        case .shutdown: return adjust(accent, hue: 0.17, brightness: 0)
        }
    }

    static func adjust(_ color: Color, hue delta: Double, brightness bDelta: Double) -> Color {
        let ns = NSColor(color).usingColorSpace(.deviceRGB) ?? NSColor(color)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        var newHue = Double(h) + delta
        newHue -= floor(newHue)
        return Color(hue: newHue, saturation: max(0.45, Double(s)), brightness: min(1, max(0.15, Double(b) + bDelta)))
    }
}

private struct WidgetHeader: View {
    let icon: String
    let title: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2.weight(.bold))
            Text(title.uppercased()).font(.caption2.weight(.bold)).tracking(0.8)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white.opacity(0.75))
    }
}

// MARK: - Disco

struct DiskEntry: TimelineEntry {
    let date: Date
    let space: DiskSpace
}

struct DiskProvider: TimelineProvider {
    func placeholder(in context: Context) -> DiskEntry {
        DiskEntry(date: .now, space: DiskSpace(total: 494_000_000_000, freeNow: 102_000_000_000, forImportantUse: 133_000_000_000))
    }

    func getSnapshot(in context: Context, completion: @escaping (DiskEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : read())
    }

    /// The app also asks for a reload after it removes files.
    func getTimeline(in context: Context, completion: @escaping (Timeline<DiskEntry>) -> Void) {
        completion(Timeline(entries: [read()], policy: .after(.now.addingTimeInterval(15 * 60))))
    }

    private func read() -> DiskEntry {
        SharedStore.useSavedLanguage()
        let space = DiskSpace.read(URL(fileURLWithPath: "/")) ?? DiskSpace(total: 0, freeNow: 0, forImportantUse: nil)
        return DiskEntry(date: .now, space: space)
    }
}

private func bytes(_ value: Int64) -> String {
    if Language.current != .portuguese {
        return value.formatted(.byteCount(style: .file, allowedUnits: [.gb, .tb]).locale(Language.current.locale))
    }
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowedUnits = [.useGB, .useTB]
    return f.string(fromByteCount: value)
}

struct DiskWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DiskEntry

    var body: some View {
        Group {
            if family == .systemSmall { small } else { medium }
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { WidgetTheme.background }
        .widgetURL(URL(string: "nebula://open/disks"))
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: 9)
            Circle()
                .trim(from: 0, to: entry.space.usedFraction)
                .stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(Int((entry.space.usedFraction * 100).rounded()))%")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(L("usado")).font(.caption2).opacity(0.75)
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(icon: "internaldrive", title: L("Disco"))
            ring.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(L("\(bytes(entry.space.free)) livres"))
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
    }

    private var medium: some View {
        HStack(spacing: 18) {
            ring.frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: 6) {
                WidgetHeader(icon: "internaldrive", title: "Macintosh HD")
                Text(bytes(entry.space.free))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.7)
                Text(L("livres de \(bytes(entry.space.total))")).font(.callout).opacity(0.8)
                if entry.space.hasNotablePurgeable {
                    Text(L("sendo \(bytes(entry.space.purgeable)) que o macOS libera quando precisar"))
                        .font(.caption2).opacity(0.7)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.white.opacity(0.85))
                            .frame(width: geo.size.width * entry.space.usedFraction)
                    }
                }
                .frame(height: 6)
            }
        }
    }
}

struct DiskWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nebula.disk", provider: DiskProvider()) { DiskWidgetView(entry: $0) }
            .configurationDisplayName(L("Disco"))
            .description(L("Espaço usado e livre no disco de inicialização."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Agendamento

struct ScheduleEntry: TimelineEntry {
    let date: Date
    let upcoming: [(kind: PowerEventKind, date: Date)]
    let rules: [PowerScheduleRule]
}

struct ScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScheduleEntry {
        let rules = [
            PowerScheduleRule(kind: .wakeOrPowerOn, days: Weekday.weekdays, minutes: 8 * 60 + 27),
            PowerScheduleRule(kind: .shutdown, days: Set(Weekday.allCases), minutes: 23 * 60),
        ]
        return ScheduleEntry(date: .now, upcoming: SharedStore.upcomingEvents(from: rules, count: 3), rules: rules)
    }

    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        let entry = read()
        completion(context.isPreview && entry.rules.isEmpty ? placeholder(in: context) : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let now = Date()
        // One entry for each moment the text changes: after each of the next
        // events, so "próximo" moves on, and at each midnight, so "amanhã"
        // turns into "hoje" and the highlighted weekday follows. Written
        // ahead of time because a reload may come late.
        let calendar = Calendar.current
        let midnights = (1...3).compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)) }
        let last = midnights.last ?? now.addingTimeInterval(24 * 3600)
        let passed = read(at: now).upcoming.map { $0.date.addingTimeInterval(1) }.filter { $0 < last }
        let entries = ([now] + Set(midnights + passed).sorted()).map { read(at: $0) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func read(at date: Date = .now) -> ScheduleEntry {
        SharedStore.useSavedLanguage()
        let rules = SharedStore.appliedRules().filter { $0.enabled && !$0.days.isEmpty }
        let upcoming = SharedStore.upcomingEvents(from: rules, skipping: SharedStore.appliedSkips(), after: date, count: 3)
        return ScheduleEntry(date: date, upcoming: upcoming, rules: rules)
    }
}

/// `now` is the entry's own date: entries are drawn before their time comes.
private func dayText(_ date: Date, from now: Date) -> String {
    let calendar = Calendar.current
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
    if days == 0 { return L("hoje") }
    if days == 1 { return L("amanhã") }
    return LocalDate.text(date, "EEE dd/MM")
}

private func timeText(_ date: Date) -> String {
    return LocalDate.clock(date)
}

struct ScheduleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ScheduleEntry

    var body: some View {
        Group {
            if family == .systemSmall { nextEvent } else {
                HStack(alignment: .top, spacing: 16) {
                    nextEvent.frame(maxWidth: .infinity, alignment: .leading)
                    week.frame(width: 150)
                }
            }
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { WidgetTheme.background }
        .widgetURL(URL(string: "nebula://open/powerSchedule"))
    }

    @ViewBuilder
    private var nextEvent: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(icon: "bolt.badge.clock", title: L("Próximo"))
            Spacer(minLength: 0)
            if let next = entry.upcoming.first {
                ZStack {
                    Circle().fill(WidgetTheme.tint(for: next.kind).gradient)
                    Image(systemName: next.kind.systemImage).font(.system(size: 15, weight: .semibold))
                }
                .frame(width: 34, height: 34)
                Text(next.kind.title).font(.callout.weight(.semibold)).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(timeText(next.date)).font(.system(size: 28, weight: .bold, design: .rounded))
                    Text(dayText(next.date, from: entry.date)).font(.caption).opacity(0.8)
                }
            } else {
                Image(systemName: "moon.stars").font(.system(size: 26))
                Text(L("Nada agendado")).font(.callout.weight(.semibold))
                Text(L("Configure no Nebula")).font(.caption).opacity(0.75)
            }
        }
    }

    /// Mon–Sun with a dot per rule, colored by kind — the same week view as
    /// the app's Agendamento screen, shrunk.
    private var week: some View {
        let today = Weekday(calendarWeekday: Calendar.current.component(.weekday, from: entry.date))
        return VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(icon: "calendar", title: L("Semana"))
            HStack(alignment: .top, spacing: 4) {
                ForEach(Weekday.allCases) { day in
                    let items = entry.rules.filter { $0.days.contains(day) }.sorted { $0.minutes < $1.minutes }
                    VStack(spacing: 4) {
                        Text(day.shortTitle)
                            .font(.caption2.weight(.bold))
                            .opacity(day == today ? 1 : 0.6)
                        ForEach(items) { rule in
                            Circle().fill(WidgetTheme.tint(for: rule.kind)).frame(width: 8, height: 8)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .top)
                    .padding(.vertical, 4)
                    .background(.white.opacity(day == today ? 0.18 : 0.06), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            if entry.upcoming.count > 1 {
                ForEach(Array(entry.upcoming.dropFirst().enumerated()), id: \.offset) { _, event in
                    HStack(spacing: 4) {
                        Image(systemName: event.kind.systemImage).font(.system(size: 9))
                        Text("\(dayText(event.date, from: entry.date)) \(timeText(event.date))").font(.caption2)
                    }
                    .opacity(0.8)
                }
            }
        }
    }
}

struct ScheduleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nebula.schedule", provider: ScheduleProvider()) { ScheduleWidgetView(entry: $0) }
            .configurationDisplayName(L("Agendamento"))
            .description(L("Próximo ligar, dormir ou desligar agendado no Nebula."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Bloqueio rápido

struct LockEntry: TimelineEntry {
    let date: Date
    /// Recorded by the app; the sandbox can't check Acessibilidade itself.
    var needsPermission = false
}

struct LockProvider: TimelineProvider {
    func placeholder(in context: Context) -> LockEntry { LockEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (LockEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : read())
    }
    // The app reloads this when the permission changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<LockEntry>) -> Void) {
        completion(Timeline(entries: [read()], policy: .never))
    }
    private func read() -> LockEntry {
        SharedStore.useSavedLanguage()
        return LockEntry(date: .now, needsPermission: SharedStore.accessibilityMissing())
    }
}

struct LockWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LockEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(icon: "lock.shield", title: L("Bloqueio rápido"))
            if family == .systemSmall {
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow { tile(.keyboard); tile(.mouse) }
                    GridRow { tile(.screen); tile(.all) }
                }
            } else {
                HStack(spacing: 8) {
                    ForEach(LockMode.allCases) { tile($0) }
                }
            }
            if entry.needsPermission {
                Label(L("precisa de permissão"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { WidgetTheme.background }
        .widgetURL(URL(string: "nebula://open/protection"))
    }

    private func tile(_ mode: LockMode) -> some View {
        // Without the permission only Tela works; the others open the screen
        // that asks for it.
        let blocked = entry.needsPermission && mode != .screen
        return Link(destination: blocked ? URL(string: "nebula://open/protection")! : SharedStore.linkURL("lock/\(mode.rawValue)")) {
            VStack(spacing: 4) {
                Image(systemName: mode.systemImage)
                    .font(.system(size: family == .systemSmall ? 15 : 20, weight: .semibold))
                    .frame(height: family == .systemSmall ? 18 : 24)
                Text(mode.title).font(.caption2.weight(.semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(mode == .all ? 0.26 : 0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(blocked ? 0.5 : 1)
        }
    }
}

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nebula.lock", provider: LockProvider()) { LockWidgetView(entry: $0) }
            .configurationDisplayName(L("Bloqueio rápido"))
            .description(L("Bloqueie teclado, mouse ou tela com um toque, pra limpar o Mac."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Manter acordado

struct AwakeEntry: TimelineEntry {
    let date: Date
    let active: Bool
    let endsAt: Date?
}

struct AwakeProvider: TimelineProvider {
    func placeholder(in context: Context) -> AwakeEntry {
        AwakeEntry(date: .now, active: true, endsAt: .now.addingTimeInterval(42 * 60))
    }

    func getSnapshot(in context: Context, completion: @escaping (AwakeEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : read(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AwakeEntry>) -> Void) {
        let now = read(at: .now)
        var entries = [now]
        // A timed session ends on its own; flip the widget right then. Any
        // other change comes from the app, which reloads this timeline.
        if now.active, let endsAt = now.endsAt {
            entries.append(AwakeEntry(date: endsAt, active: false, endsAt: nil))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    private func read(at date: Date) -> AwakeEntry {
        SharedStore.useSavedLanguage()
        let state = SharedStore.awakeState()
        return AwakeEntry(date: date, active: state.active, endsAt: state.endsAt)
    }
}

struct AwakeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AwakeEntry

    private var toggleURL: URL { SharedStore.linkURL(entry.active ? "awake/off" : "awake/forever") }

    var body: some View {
        Group {
            if family == .systemSmall {
                status
            } else {
                HStack(spacing: 14) {
                    status.frame(maxWidth: .infinity, alignment: .leading)
                    presets.frame(width: 150)
                }
            }
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { WidgetTheme.background }
        .widgetURL(toggleURL)
    }

    private var cup: some View {
        ZStack {
            Circle().fill(entry.active ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.16)))
            Image(systemName: entry.active ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(entry.active ? WidgetTheme.accent : .white)
        }
        .frame(width: 42, height: 42)
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(icon: "cup.and.heat.waves", title: L("Manter acordado"))
            Spacer(minLength: 0)
            cup
            if entry.active, let endsAt = entry.endsAt, let countdown = SharedStore.countdown(to: endsAt, from: entry.date) {
                Text(timerInterval: countdown, countsDown: true)
                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                Text(L("até \(timeText(endsAt))")).font(.caption).opacity(0.8)
            } else if entry.active && entry.endsAt == nil {
                Text(L("Sem limite")).font(.system(size: 22, weight: .bold, design: .rounded))
                Text(L("toque pra desligar")).font(.caption).opacity(0.8)
            } else {
                Text(L("Desligado")).font(.system(size: 22, weight: .bold, design: .rounded))
                Text(L("toque pra manter acordado")).font(.caption).opacity(0.8)
            }
        }
    }

    private var presets: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) { preset("30 min", "30"); preset("1 h", "60") }
            HStack(spacing: 6) { preset("2 h", "120"); preset("∞", "forever") }
            if entry.active {
                Link(destination: SharedStore.linkURL("awake/off")) {
                    Text(L("Desligar"))
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private func preset(_ label: String, _ value: String) -> some View {
        Link(destination: SharedStore.linkURL("awake/\(value)")) {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

struct AwakeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nebula.awake", provider: AwakeProvider()) { AwakeWidgetView(entry: $0) }
            .configurationDisplayName(L("Manter acordado"))
            .description(L("Deixa o Mac acordado por um tempo, ou desliga, com um toque."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Áudio

/// Runs here, in the widgets' process. The app does the switching.
struct UseAudioDevice: AppIntent {
    static let title: LocalizedStringResource = "Switch audio device"
    static let isDiscoverable = false

    @Parameter(title: "Side") var side: String
    @Parameter(title: "Device") var uid: String

    init() {}
    init(_ side: AudioSide, _ uid: String) {
        self.side = side.rawValue
        self.uid = uid
    }

    /// macOS draws the widget again as soon as this returns, so it waits for
    /// the switch, which takes a moment with Bluetooth.
    func perform() async throws -> some IntentResult {
        guard let side = AudioSide(rawValue: side) else { return .result() }
        SharedStore.saveAudioRequest(AudioRequest(side: side.rawValue, uid: uid, at: Date()))
        AudioRequest.send()
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(100))
            if SharedStore.audioBoard()?.items(side).first(where: \.inUse)?.id == uid { return .result() }
        }
        // Nobody took it: the app isn't running, even if it never said goodbye.
        if SharedStore.audioRequest() != nil {
            SharedStore.saveAudioRequest(nil)
            var board = SharedStore.audioBoard() ?? AudioBoard()
            board.appIsOpen = false
            SharedStore.saveAudioBoard(board)
        }
        return .result()
    }
}

struct AudioEntry: TimelineEntry {
    let date: Date
    let board: AudioBoard
}

struct AudioProvider: TimelineProvider {
    func placeholder(in context: Context) -> AudioEntry {
        let mac = AudioDevice(uid: "mac", name: "MacBook", kind: .builtIn), headset = AudioDevice(uid: "bt", name: "Bluetooth", kind: .bluetooth)
        var snapshot = AudioSnapshot(devices: [.mic: [mac, headset], .output: [headset, mac]])
        snapshot.current = [.mic: "mac", .output: "bt"]
        return AudioEntry(date: .now, board: AudioBoard(snapshot: snapshot, pins: [:]))
    }

    func getSnapshot(in context: Context, completion: @escaping (AudioEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : read())
    }

    // The app reloads this whenever a device or a choice changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<AudioEntry>) -> Void) {
        completion(Timeline(entries: [read()], policy: .never))
    }

    private func read() -> AudioEntry {
        SharedStore.useSavedLanguage()
        return AudioEntry(date: .now, board: SharedStore.audioBoard() ?? AudioBoard())
    }
}

/// One list, or both side by side.
struct AudioWidgetView: View {
    let entry: AudioEntry
    let sides: [AudioSide]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(sides) { column($0) }
            }
            if !entry.board.appIsOpen {
                Text(L("Abra o Nebula para trocar")).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { WidgetTheme.background }
        .widgetURL(URL(string: "nebula://open/audio"))
    }

    private func column(_ side: AudioSide) -> some View {
        let items = entry.board.items(side, fitting: entry.board.appIsOpen ? 3 : 2)
        return VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(icon: side == .mic ? "mic" : "speaker.wave.2", title: side == .mic ? L("Microfone") : L("Saída de som"))
            ForEach(items) { item in
                // Without the app a click just opens it, like the rest of the widget.
                if item.inUse || !entry.board.appIsOpen {
                    row(item, side)
                } else {
                    Button(intent: UseAudioDevice(side, item.id)) { row(item, side) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Usar \(item.device.name)"))
                }
            }
            if items.isEmpty { Text(L("nenhum")).font(.caption).opacity(0.75) }
            // Keeps the rows the same size with one or two devices.
            ForEach(0..<max(0, 3 - items.count), id: \.self) { _ in Color.clear }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ item: AudioBoard.Item, _ side: AudioSide) -> some View {
        HStack(spacing: 6) {
            Image(systemName: item.device.kind.systemImage(side)).font(.system(size: 11, weight: .semibold)).frame(width: 16)
            Text(item.device.name)
                .font(.caption2.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            if item.pinned { Image(systemName: "pin.fill").font(.system(size: 8)).accessibilityLabel(L("Fixo")) }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(item.inUse ? WidgetTheme.accentText : .white)
        .background(.white.opacity(item.inUse ? 0.95 : 0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct MicWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nebula.mic", provider: AudioProvider()) { AudioWidgetView(entry: $0, sides: [.mic]) }
            .configurationDisplayName(L("Microfone"))
            .description(L("Troque o microfone com um clique."))
            .supportedFamilies([.systemSmall])
    }
}

struct OutputWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nebula.output", provider: AudioProvider()) { AudioWidgetView(entry: $0, sides: [.output]) }
            .configurationDisplayName(L("Saída de som"))
            .description(L("Troque entre o fone e os alto-falantes com um clique."))
            .supportedFamilies([.systemSmall])
    }
}

struct AudioWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nebula.audio", provider: AudioProvider()) { AudioWidgetView(entry: $0, sides: AudioSide.allCases) }
            .configurationDisplayName(L("Áudio"))
            .description(L("Microfone e saída de som lado a lado, para trocar com um clique."))
            .supportedFamilies([.systemMedium])
    }
}

// MARK: - Bundle

@main
struct NebulaWidgetBundle: WidgetBundle {
    // The names in the widget gallery are read before any timeline.
    init() { SharedStore.useSavedLanguage() }

    var body: some Widget {
        DiskWidget()
        ScheduleWidget()
        LockWidget()
        AwakeWidget()
        MicWidget()
        OutputWidget()
        AudioWidget()
    }
}
