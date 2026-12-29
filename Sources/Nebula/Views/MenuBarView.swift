import SwiftUI

/// The icon in the menu bar.
struct MenuBarLabel: View {
    @ObservedObject private var awake = AwakeController.shared
    @ObservedObject private var center = ProtectionCenter.shared

    var body: some View {
        let now = Date()
        let status = MenuBarStatus.current(session: awake.session, scheduledWake: awake.scheduledWake, locked: center.active, now: now)
        Image(systemName: status.systemImage)
            .accessibilityLabel(status.title(now: now))
    }
}

/// The panel under it. Works with the main window closed, so everything here
/// goes through the shared controllers.
///
/// Always white on the app's own dark surface, whatever the theme or the
/// wallpaper: the panel's glass can't promise contrast.
struct MenuBarView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var awake = AwakeController.shared
    @ObservedObject private var center = ProtectionCenter.shared
    @ObservedObject private var audio = AudioController.shared
    @State private var nextEvent: (kind: PowerEventKind, date: Date)?
    @State private var freeBytes: Int64?

    private var presets: [(label: String, minutes: Int?)] { [("30 min", 30), ("1 h", 60), ("2 h", 120), (L("Sem limite"), nil)] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            awakeCard
            if let wake = awake.scheduledWake { scheduledWakeCard(wake) }
            audioCard
            lockCard
            infoCard
            HStack(spacing: 8) {
                Button(L("Abrir Nebula")) { MainWindow.show() }
                Button(L("Sair")) { NSApp.terminate(nil) }
            }
            .buttonStyle(MenuBarButtonStyle())
        }
        .padding(12)
        .frame(width: 320)
        .foregroundStyle(.white)
        .background(theme.surfaceDark)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: refresh)
        // The panel may be kept around between openings; taking the keyboard
        // is what tells it was opened again.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refresh() }
    }

    private func refresh() {
        awake.refreshScheduledWake()
        center.refreshPermission()
        nextEvent = SharedStore.upcomingEvents(from: SharedStore.appliedRules(), skipping: SharedStore.appliedSkips()).first
        Task { freeBytes = await Task.detached { DiskSpace.read(URL(fileURLWithPath: "/"))?.free }.value }
    }

    // MARK: - Manter acordado

    private var awakeCard: some View {
        card {
            HStack(spacing: 10) {
                Image(systemName: awake.isActive ? "cup.and.heat.waves.fill" : "cup.and.saucer").font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Manter acordado")).font(.callout.weight(.semibold))
                    awakeState
                }
                Spacer(minLength: 0)
                if awake.isActive {
                    Button(L("Parar")) { awake.stop() }.buttonStyle(MenuBarButtonStyle(fills: false))
                }
            }
            HStack(spacing: 6) {
                ForEach(presets, id: \.label) { preset in
                    Button(preset.label) { awake.start(minutes: preset.minutes) }
                        .buttonStyle(MenuBarButtonStyle(accent: isChosen(preset.minutes) ? theme.accentColor : nil))
                }
            }
            secondary(L("Telas: \(awake.screenMode.statusText(externalScreenAvailable: awake.externalScreenAvailable))"))
            if let notice = awake.notice {
                warning(notice) { awake.dismissNotice() }
            }
        }
    }

    @ViewBuilder
    private var awakeState: some View {
        let now = Date()
        if awake.isActive, let end = awake.endsAt, let countdown = awake.session?.countdown(at: now) {
            HStack(spacing: 4) {
                Text(timerInterval: countdown, countsDown: true).font(.callout.monospacedDigit())
                secondary(L("até \(ShortWhen.text(end, now: now))"))
            }
        } else {
            secondary(awake.isActive ? L("Ligado, sem limite") : L("Desligado"))
        }
        if let label = awake.label { secondary(label) }
    }

    private func isChosen(_ minutes: Int?) -> Bool {
        awake.choice == minutes.map { .minutes($0) } ?? .unlimited
    }

    private func scheduledWakeCard(_ wake: ScheduledWake) -> some View {
        card {
            HStack(spacing: 10) {
                Image(systemName: "sunrise").font(.title3)
                Text(L("Mac \(MenuBarStatus.scheduledText(wake.endsAt, now: Date()))")).font(.callout)
                Spacer(minLength: 0)
                Button(L("Encerrar")) { awake.endScheduledWake() }.buttonStyle(MenuBarButtonStyle(fills: false))
            }
        }
    }

    // MARK: - Áudio

    private var audioCard: some View {
        card {
            Text(L("Áudio")).font(.callout.weight(.semibold))
            ForEach(AudioSide.allCases) { audioRow($0) }
        }
    }

    private func audioRow(_ side: AudioSide) -> some View {
        let current = audio.snapshot.device(side)
        let isOn = audio.pin(side).isOn
        return VStack(alignment: .leading, spacing: 4) {
            Menu {
                ForEach(audio.snapshot.devices[side] ?? []) { device in
                    Toggle(device.name, isOn: Binding(get: { device.uid == current?.uid }, set: { _ in audio.use(device.uid, side) }))
                }
                Divider()
                Toggle(side == .mic ? L("Fixar o microfone") : L("Fixar a saída de som"), isOn: Binding(get: { isOn }, set: { audio.setOn($0, side) }))
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: side == .mic ? "mic" : "speaker.wave.2").frame(width: 18)
                    Text(current?.name ?? L("nenhum")).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    if isOn { Image(systemName: "pin.fill").font(.caption2) }
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .padding(.horizontal, 6)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(MenuBarButtonStyle())
            .accessibilityLabel(side == .mic ? L("Microfone") : L("Saída de som"))
            .accessibilityValue(current?.name ?? L("nenhum"))
            if audio.once[side] != nil {
                HStack {
                    secondary(L("Só desta vez"))
                    Spacer(minLength: 0)
                    Button(L("Voltar ao fixo")) { audio.endOnce(side) }.buttonStyle(MenuBarButtonStyle(fills: false))
                }
            }
        }
    }

    // MARK: - Bloqueios

    private var lockCard: some View {
        card {
            Text(L("Bloqueios")).font(.callout.weight(.semibold))
            if center.isLocked {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LockPlan.title(center.active)).font(.callout)
                        secondary(center.statusText)
                    }
                    Spacer(minLength: 0)
                    if LockPlan.offersButton(center.active) {
                        Button(L("Desbloquear")) { center.unlockAll() }.buttonStyle(MenuBarButtonStyle(fills: false))
                    }
                }
            } else {
                HStack(spacing: 6) {
                    ForEach(LockMode.allCases) { mode in
                        let allowed = center.hasPermission || mode == .screen
                        Button { center.lock(mode) } label: {
                            VStack(spacing: 4) {
                                Image(systemName: mode.systemImage).frame(height: 16)
                                Text(mode.title)
                            }
                        }
                        .buttonStyle(MenuBarButtonStyle())
                        .disabled(!allowed)
                        .help(allowed ? mode.subtitle : L("Precisa da permissão de Acessibilidade"))
                    }
                }
                if !center.hasPermission {
                    HStack {
                        secondary(L("Teclado, Mouse e Geral precisam da permissão de Acessibilidade."))
                        Spacer(minLength: 0)
                        Button(L("Abrir Ajustes")) { SystemSettings.openAccessibility() }
                            .buttonStyle(MenuBarButtonStyle(fills: false))
                    }
                }
            }
            if let notice = center.notice {
                warning("\(notice.title). \(notice.detail)") { center.notice = nil }
            }
        }
    }

    // MARK: - Agendamento and disk

    private var infoCard: some View {
        card {
            infoRow("bolt.badge.clock", L("Próximo evento"),
                    nextEvent.map { "\($0.kind.title) \(ShortWhen.text($0.date, now: Date(), sayToday: true))" } ?? L("Nada agendado"))
            infoRow("internaldrive", L("Espaço livre"), freeBytes.map(ByteFormat.string) ?? "…")
        }
    }

    private func infoRow(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 18)
            Text(title)
            Spacer(minLength: 8)
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Pieces

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous))
    }

    private func secondary(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.white.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ text: String, dismiss: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            secondary(text)
            Spacer(minLength: 0)
            Button(L("Entendi"), action: dismiss).buttonStyle(MenuBarButtonStyle(fills: false))
        }
    }
}

/// Its own style because the system ones recolor the label (accent when
/// focused, grey when the panel isn't key), which is unreadable here.
private struct MenuBarButtonStyle: ButtonStyle {
    var accent: Color?
    /// Takes the whole width available, for buttons side by side.
    var fills = true

    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, pressed: configuration.isPressed, accent: accent, fills: fills)
    }

    /// A view, so it can read the environment.
    private struct Face<Label: View>: View {
        @EnvironmentObject private var theme: ThemeSettings
        @Environment(\.isEnabled) private var isEnabled
        let label: Label
        let pressed: Bool
        let accent: Color?
        let fills: Bool

        var body: some View {
            label
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(accent?.readableForeground ?? .white)
                .padding(.horizontal, fills ? 4 : 10)
                .padding(.vertical, 7)
                .frame(maxWidth: fills ? .infinity : nil)
                .background(accent ?? theme.surfaceCardHover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(isEnabled ? (pressed ? 0.7 : 1) : 0.45)
        }
    }
}
