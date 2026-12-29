import SwiftUI

struct AwakeView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var awake = AwakeController.shared
    @ObservedObject private var schedule = PowerScheduleManager.shared
    @State private var untilTime = Calendar.current.date(byAdding: .hour, value: 2, to: Date()) ?? Date()

    private let presets: [(label: String, minutes: Int?)] = [
        ("15 min", 15), ("30 min", 30), ("1 h", 60), ("2 h", 120), ("4 h", 240), ("Sem limite", nil),
    ]

    var body: some View {
        ChannelPage {
                if let notice = awake.notice { noticeCard(notice) }
                hero
                if awake.isActive, let wake = awake.scheduledWake { scheduledCard(wake) }
                interruptionCard
                durationCard
                AwakeUntilDoneCard()
                optionsCard
                if awake.hasBattery { batteryCard }
        }
        .channelToolbar(title: "Manter acordado", subtitle: "Impede o Mac de dormir enquanto você precisa.")
        .task {
            // The minutes after a scheduled wake belong to another process,
            // which doesn't tell anyone when it starts.
            while !Task.isCancelled {
                awake.refreshScheduledWake()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    // MARK: - Notices

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content).nebulaCard()
    }

    private func noticeCard(_ text: String) -> some View {
        card {
            HStack(spacing: 10) {
                Image(systemName: awake.noticeIsGoodNews ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(awake.noticeIsGoodNews ? .green : .orange)
                Text(text).font(.callout)
                Spacer()
                Button("Entendi") { awake.dismissNotice() }.buttonStyle(.bordered)
            }
        }
    }

    /// Only when both are on: alone, the scheduled one takes the hero.
    private func scheduledCard(_ wake: ScheduledWake) -> some View {
        card {
            HStack(spacing: 10) {
                Image(systemName: "sunrise").foregroundStyle(theme.accentText)
                Text(Self.scheduledText(wake)).font(.callout)
                Spacer()
                Button("Encerrar") { awake.endScheduledWake() }.buttonStyle(.bordered)
            }
        }
    }

    /// A scheduled sleep or shutdown happens even with the Mac being kept
    /// awake, so say it before it does.
    @ViewBuilder
    private var interruptionCard: some View {
        let now = Date()
        let rules = SharedStore.appliedRules(), skips = SharedStore.appliedSkips()
        if awake.isActive, let session = awake.session,
           let event = session.interruption(rules: rules, skips: skips, now: now) {
            let day = CalendarDay(event.date)
            let others = SharedStore.upcomingEvents(from: rules, skipping: skips, after: now, count: 50)
                .filter { CalendarDay($0.date) == day && $0.date != event.date }
            card {
                Label {
                    Text("Mesmo acordado, o Mac vai \(event.kind.title.lowercased()) \(Self.whenText(event.date)), pela regra do Agendamento.")
                        .font(.callout.weight(.medium))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                HStack(spacing: 10) {
                    if let end = AwakeSession.endBefore(event.date, now: now) {
                        Button("Terminar antes") { awake.end(by: end) }
                            .help("A sessão passa a acabar às \(Self.timeText(end)).")
                    }
                    Button("Pular nesse dia (pede senha)") { schedule.skipNow(day) }
                        .disabled(schedule.isApplying)
                    if schedule.isApplying { ProgressView().controlSize(.small) }
                }
                .buttonStyle(.bordered)
                Text(others.isEmpty
                     ? "Pular vale para o dia inteiro: nenhuma regra roda nele."
                     : "Pular vale para o dia inteiro. Também não roda: \(others.map { "\($0.kind.title) às \(Self.timeText($0.date))" }.joined(separator: ", ")).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let error = schedule.lastError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        let text = heroText
        return HeroCard(eyebrow: awake.isActive || awake.scheduledWake != nil ? "Acordado" : "Desligado",
                        title: text.title, details: text.details, info: .awake(hasBattery: awake.hasBattery)) {
            Button {
                if awake.isActive { awake.stop() } else { awake.start(minutes: nil) }
            } label: {
                ZStack {
                    Circle()
                        .fill(.white.opacity(awake.isActive ? 0.95 : 0.14))
                    Circle()
                        .strokeBorder(.white.opacity(0.3), lineWidth: 1)
                    Image(systemName: awake.isActive ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(awake.isActive ? theme.heroButtonText : .white)
                        .symbolEffect(.pulse, isActive: awake.isActive)
                }
                .frame(width: 88, height: 88)
                .shadow(color: .white.opacity(awake.isActive ? 0.45 : 0), radius: 18)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(awake.isActive ? "Desligar" : "Manter acordado sem limite")
            .accessibilityLabel(awake.isActive ? "Desligar" : "Manter acordado sem limite")
        } trailing: {
            if awake.isActive {
                Button("Desligar") { awake.stop() }.buttonStyle(HeroButtonStyle())
            } else if awake.scheduledWake != nil {
                Button("Encerrar") { awake.endScheduledWake() }.buttonStyle(HeroButtonStyle())
            }
        }
    }

    private var heroText: (title: Text, details: [String]) {
        if let process = awake.process {
            let details = [awake.endsAt.map { "no máximo até \(Self.shortWhenText($0))" },
                           awake.screenMode.statusText(externalScreenAvailable: awake.externalScreenAvailable)] as [String?]
            return (Text(process.label.prefix(1).uppercased() + process.label.dropFirst()), [details.compactMap { $0 }.joined(separator: " · ")])
        }
        if let endsAt = awake.endsAt, let countdown = awake.session?.countdown(at: Date()) {
            return (Text(timerInterval: countdown, countsDown: true), [(["até \(Self.shortWhenText(endsAt))"] + sessionDetails).joined(separator: " · ")])
        }
        if awake.isActive { return (Text("Sem limite"), [(["Até você desligar"] + sessionDetails).joined(separator: " · ")]) }
        if let wake = awake.scheduledWake {
            return (Text(Self.scheduledText(wake)), ["Depois disso, o Mac volta a dormir normalmente."])
        }
        return (Text("O Mac dorme normalmente"), ["Escolha um tempo abaixo, ou toque na xícara."])
    }

    private var sessionDetails: [String] {
        [awake.screenMode.statusText(externalScreenAvailable: awake.externalScreenAvailable), awake.label].compactMap { $0 }
    }

    // MARK: - Duration

    private func isChosen(_ minutes: Int?) -> Bool {
        awake.choice == minutes.map { .minutes($0) } ?? .unlimited
    }

    private var durationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Por quanto tempo", info: .duration)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: presets.count), spacing: 10) {
                ForEach(presets, id: \.label) { preset in
                    Button {
                        awake.start(minutes: preset.minutes)
                    } label: {
                        Text(preset.label)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(isChosen(preset.minutes) ? theme.accentColor.readableForeground : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                            .background(isChosen(preset.minutes) ? theme.accentColor : theme.surfaceCardHover,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                Text("Até às").font(.callout)
                DatePicker("", selection: $untilTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .frame(width: 100)
                // Redrawn as time passes: "hoje" turns into "amanhã" by itself.
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    Button("Manter até \(Self.whenText(Self.nextOccurrence(of: untilTime)))") {
                        awake.start(until: Self.nextOccurrence(of: untilTime))
                    }
                }
                .buttonStyle(.bordered)
                if awake.choice == .until, let endsAt = awake.endsAt {
                    Label("Marcado: \(Self.shortWhenText(endsAt))", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .nebulaCard()
    }

    // MARK: - Options

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Telas", info: .screens)

            HStack(spacing: 10) {
                ForEach(AwakeScreenMode.allCases) { mode in
                    let selected = awake.screenMode == mode
                    let unavailable = mode == .externalOnly && !awake.externalScreenAvailable
                    Button {
                        awake.screenMode = mode
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: mode.systemImage)
                                .font(.system(size: 22, weight: .medium))
                                .frame(height: 26)
                            Text(mode.title)
                                .font(.callout.weight(.semibold))
                        }
                        .foregroundStyle(selected ? theme.accentColor.readableForeground : Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(selected ? theme.accentColor : theme.surfaceCardHover,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .opacity(unavailable && !selected ? 0.55 : 1)
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(awake.screenMode.detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            if awake.screenMode == .externalOnly && !awake.externalScreenAvailable {
                Label("Conecte uma segunda tela (com a tampa aberta) para apagar só a tela do Mac. Sem ela, as telas ficam ligadas.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if awake.screenMode == .mayTurnOff {
                Button("Apagar telas agora", systemImage: "moon.fill") { awake.turnScreensOffNow() }
                    .buttonStyle(.bordered)
                    .disabled(!awake.isActive)
                    .help(awake.isActive ? "O Mac continua acordado. Mexa no mouse ou no teclado para acender." : "Ligue o Manter acordado antes.")
            }
        }
        .nebulaCard()
    }

    // MARK: - Battery

    private var batteryCard: some View {
        card {
            HStack(spacing: 10) {
                Image(systemName: "battery.25percent").foregroundStyle(theme.accentText)
                Text("Parar quando a bateria chegar a")
                Picker("", selection: $awake.lowBattery.percent) {
                    ForEach(LowBatteryRule.choices, id: \.self) { Text("\($0)%").tag($0) }
                }
                .labelsHidden()
                .frame(width: 80)
                .disabled(!awake.lowBattery.enabled)
                InfoButton(info: .lowBattery)
                Spacer()
                Toggle("Parar com bateria fraca", isOn: $awake.lowBattery.enabled).labelsHidden().toggleStyle(.switch)
            }
            .font(.callout)
        }
    }

    // MARK: - Helpers

    private static func nextOccurrence(of time: Date) -> Date {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return AwakeSession.nextOccurrence(hour: c.hour ?? 0, minute: c.minute ?? 0, after: Date())
    }

    private static func scheduledText(_ wake: ScheduledWake) -> String {
        // The process can outlive its own timeout if the Mac slept meanwhile.
        wake.endsAt > Date() ? "Acordado pelo agendamento até \(timeText(wake.endsAt))" : "Acordado pelo agendamento"
    }

    /// "hoje às 22:00", "amanhã às 07:00", "sex. 02/01 às 07:00"
    private static func whenText(_ date: Date) -> String {
        "\(dayText(date) ?? "hoje") às \(timeText(date))"
    }

    /// Same, without saying "hoje".
    private static func shortWhenText(_ date: Date) -> String {
        dayText(date).map { "\($0) às \(timeText(date))" } ?? timeText(date)
    }

    /// nil for today.
    private static func dayText(_ date: Date) -> String? {
        if Calendar.current.isDateInToday(date) { return nil }
        if Calendar.current.isDateInTomorrow(date) { return "amanhã" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "EEE dd/MM"
        return f.string(from: date)
    }

    private static func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}
