import SwiftUI
import AppKit

private extension PowerEventKind {
    /// Every kind uses the accent picked in Configurações — the icon already
    /// tells the kinds apart, and neighbouring hues clashed with the theme.
    func tint(_ accent: Color) -> Color { accent }
}

struct PowerScheduleView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var manager = PowerScheduleManager.shared
    @State private var showClearConfirm = false

    private var hasInvalidRule: Bool { manager.rules.contains { $0.enabled && $0.days.isEmpty } }
    private var nothingEnabled: Bool { !manager.rules.contains { $0.enabled } }
    private var systemHasSomething: Bool { !manager.nebulaEvents.isEmpty || !manager.repeatingEvents.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                banners
                hero
                weekCard
                rulesSection
                PowerSkipsCard(manager: manager)
            }
            .padding(24)
        }
        .channelToolbar(
            title: L("Agendamento"),
            subtitle: L("Ligar, dormir ou desligar sozinho, quantas regras quiser.")
        ) {
            Button {
                if nothingEnabled && systemHasSomething {
                    showClearConfirm = true
                } else {
                    manager.apply()
                }
            } label: {
                if manager.isApplying {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("Aplicando…")) }
                } else {
                    Text(L("Salvar"))
                }
            }
            .buttonStyle(.glassProminent)
            .disabled(manager.isApplying || hasInvalidRule || !manager.conflicts.isEmpty || !manager.hasUnsavedChanges)
            .help(L("O Mac pede a senha de administrador uma vez por Salvar."))
        }
        .onAppear { manager.load() }
        .confirmationDialog(
            L("Nenhuma regra está ligada — salvar vai remover o agendamento do Nebula e o agendamento recorrente do sistema."),
            isPresented: $showClearConfirm,
            titleVisibility: .visible
        ) {
            Button(L("Remover agendamento"), role: .destructive) { manager.apply() }
            Button(L("Voltar"), role: .cancel) {}
        }
    }

    // MARK: - Banners

    @ViewBuilder
    private var banners: some View {
        if let error = manager.lastError {
            banner(error, systemImage: "exclamationmark.triangle.fill", tint: .orange)
        }
        if let success = manager.lastSuccess {
            banner(success, systemImage: "checkmark.circle.fill", tint: .green)
        }
        if !manager.conflicts.isEmpty {
            banner((manager.conflicts.map(\.message) + [L("Mude ou desligue uma delas para poder salvar.")]).joined(separator: "\n"),
                   systemImage: "exclamationmark.triangle.fill", tint: .orange)
        }
        if manager.needsUpgrade {
            banner(L("Esta versão melhora o serviço do agendamento: dá para encerrar os 15 minutos acordado pelo app, pular dias e renovar quando o Mac liga. Toque em Salvar uma vez para valer."),
                   systemImage: "arrow.up.circle.fill", tint: theme.accentColor)
        }
        if manager.holidaysRunningOut {
            banner(L("Os feriados gravados no Mac estão acabando. Toque em Salvar para gravar os próximos."), systemImage: "calendar.badge.exclamationmark", tint: .orange)
        }
        if manager.importedFromSystem {
            banner(L("Importei o agendamento que o Mac já tinha como regra. Ao salvar, ele passa a ser gerenciado por aqui."), systemImage: "square.and.arrow.down", tint: theme.accentColor)
        }
    }

    private func banner(_ text: String, systemImage: String, tint: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: systemImage).foregroundStyle(tint) }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .nebulaCard(padding: 14)
    }

    // MARK: - Hero: what happens next

    /// Every minute, so an event that just happened is never "the next one".
    private var hero: some View {
        TimelineView(.everyMinute) { context in heroCard(now: context.date) }
    }

    private func heroCard(now: Date) -> some View {
        let next = manager.nebulaEvents.first { ($0.date ?? .distantPast) > now }
        let text = heroText(next)
        return HeroCard(eyebrow: L("Próximo evento"), title: text.title, details: text.details, info: .schedule) {
            GlossyOrb(systemImage: next?.kind?.systemImage ?? "bolt.badge.clock", size: 76)
        } trailing: {
            if let date = next?.date, !manager.skips.skips(CalendarDay(date)) {
                Button(L("Pular esse dia")) { manager.skips.skippedDays.insert(CalendarDay(date)) }
                    .buttonStyle(HeroButtonStyle(prominent: false))
                    .help(L("Nenhuma regra roda nesse dia. Vale depois de Salvar."))
            }
        }
    }

    private func heroText(_ next: SystemPowerEvent?) -> (title: String, details: [String]) {
        if let next, let date = next.date {
            var details = ["\(Self.relativeText(date)) · \(Self.dateText(date))"]
            if manager.skips.skips(CalendarDay(date)) { details.append(L("Vai ser pulado depois de Salvar.")) }
            return (next.kind?.title ?? next.rawKind, details)
        }
        if manager.hasUnsavedChanges && manager.rules.contains(where: { $0.enabled && !$0.days.isEmpty }) {
            return (L("Falta salvar"), [L("Suas regras ainda não estão no Mac. Toque em Salvar.")])
        }
        if let pausedUntil = SharedStore.appliedSkips().current().pausedUntil {
            return (L("Em pausa"), [L("Nenhuma regra roda até \(PowerSkipsCard.dayText(pausedUntil)).")])
        }
        return (L("Nada agendado"), [L("Crie uma regra abaixo e toque em Salvar.")])
    }

    // MARK: - Week at a glance

    private var weekCard: some View {
        let today = Weekday(calendarWeekday: Calendar.current.component(.weekday, from: Date()))
        let active = manager.rules.filter { $0.enabled }
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle(L("Sua semana"), info: .week)
            HStack(alignment: .top, spacing: 8) {
                ForEach(Weekday.allCases) { day in
                    let items = active.filter { $0.days.contains(day) }.sorted { $0.minutes < $1.minutes }
                    // The next time this weekday comes, today included.
                    let skipped = !items.isEmpty && manager.skips.skips(CalendarDay.today.adding(days: (day.rawValue - today.rawValue + 7) % 7))
                    VStack(spacing: 6) {
                        Text(String(day.fullTitle.prefix(3)).uppercased())
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(day == today ? theme.accentText : .secondary)
                        if items.isEmpty {
                            Text("—").font(.caption).foregroundStyle(.tertiary).padding(.top, 4)
                        }
                        ForEach(items) { rule in
                            HStack(spacing: 3) {
                                Image(systemName: rule.kind.systemImage).font(.system(size: 9, weight: .bold))
                                Text(rule.timeText).font(.caption2.monospacedDigit().weight(.semibold))
                            }
                            .foregroundStyle(rule.kind.tint(theme.accentColor).readableForeground)
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                            .background(rule.kind.tint(theme.accentColor), in: Capsule())
                            .opacity(skipped ? 0.35 : 1)
                        }
                        if skipped {
                            Text(L("pulado")).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, minHeight: 74, alignment: .top)
                    .background(day == today ? theme.accentColor.opacity(0.14) : theme.surfaceCardHover.opacity(0.5),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .nebulaCard()
    }

    // MARK: - Rules

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(L("Regras"), info: .rules(fileVaultOn: manager.fileVaultOn))

            ForEach($manager.rules) { $rule in
                ruleCard($rule)
            }

            newRuleCard

            if systemHasSomething { systemSection }
        }
    }

    private var newRuleCard: some View {
        Menu {
            ForEach(PowerEventKind.allCases) { kind in
                Button {
                    manager.rules.append(PowerScheduleRule(kind: kind))
                } label: {
                    Label(kind.title, systemImage: kind.systemImage)
                }
            }
        } label: {
            // Explicit colors: with the app focused, the system tint (the
            // accent) becomes a plain label's color, which on an
            // accent-tinted card is nearly invisible.
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                Text(L("Nova regra")).fontWeight(.medium)
            }
            .font(.callout)
            .foregroundStyle(Color.primary.opacity(0.9))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    private func ruleCard(_ rule: Binding<PowerScheduleRule>) -> some View {
        let value = rule.wrappedValue
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(value.kind.tint(theme.accentColor).gradient)
                    Image(systemName: value.kind.systemImage)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(value.kind.tint(theme.accentColor).readableForeground)
                }
                .frame(width: 42, height: 42)
                .shadow(color: value.kind.tint(theme.accentColor).opacity(0.5), radius: 8, y: 3)

                VStack(alignment: .leading, spacing: 2) {
                    // A Menu with an explicit label, not a Picker: with the
                    // app focused the Picker's label takes the accent color,
                    // which disappears on the accent-tinted card.
                    Menu {
                        ForEach(PowerEventKind.allCases) { kind in
                            Button {
                                rule.wrappedValue.kind = kind
                            } label: {
                                Label(kind.title, systemImage: kind.systemImage)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(value.kind.title).font(.title3.weight(.semibold))
                            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold))
                        }
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    Text(value.days.isEmpty ? L("nenhum dia") : Weekday.summary(value.days))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 6)
                }

                Spacer()

                Text(value.timeText)
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value.enabled ? Color.primary : Color.secondary)

                Toggle(L("Regra ligada"), isOn: rule.enabled).labelsHidden().toggleStyle(.switch)
                Button(role: .destructive) {
                    manager.rules.removeAll { $0.id == value.id }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L("Remover regra"))
            }

            HStack(spacing: 6) {
                ForEach(Weekday.allCases) { day in
                    dayToggle(day, selection: rule.days, tint: value.kind.tint(theme.accentColor))
                }
                Spacer()
                Text(L("Horário")).font(.caption).foregroundStyle(.secondary)
                DatePicker("", selection: rule.time, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .frame(width: 100)
            }
            .opacity(value.enabled ? 1 : 0.45)

            if value.enabled && value.days.isEmpty {
                Text(L("Escolha pelo menos um dia."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let conflict = manager.conflicts.first(where: { $0.first == value.id || $0.second == value.id }) {
                Text(conflict.message)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .nebulaCard()
        .overlay(alignment: .leading) {
            Capsule()
                .fill(value.kind.tint(theme.accentColor).opacity(value.enabled ? 0.9 : 0.25))
                .frame(width: 4)
                .padding(.vertical, 14)
        }
    }

    private func dayToggle(_ day: Weekday, selection: Binding<Set<Weekday>>, tint: Color) -> some View {
        let isOn = selection.wrappedValue.contains(day)
        return Button {
            if isOn { selection.wrappedValue.remove(day) } else { selection.wrappedValue.insert(day) }
        } label: {
            Text(day.shortTitle)
                .font(.caption.bold())
                .foregroundStyle(isOn ? tint.readableForeground : .secondary)
                .frame(width: 28, height: 28)
                .background(isOn ? tint : theme.surfaceCardHover, in: Circle())
        }
        .buttonStyle(.plain)
        .help(day.fullTitle)
    }

    // MARK: - What the system has

    private var systemSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(L("No sistema agora"), info: .inSystem)

            ForEach(manager.repeatingEvents) { event in
                let text = PowerScheduleManager.describeRepeating(event)
                systemRow(
                    kind: event.kind,
                    title: event.kind?.title ?? event.rawKind,
                    detail: "\(text.time) · \(text.days)",
                    badge: L("recorrente do sistema")
                )
            }
            ForEach(nebulaGroups, id: \.key) { group in
                systemRow(
                    kind: group.kind,
                    title: group.kind.title,
                    detail: L("\(group.time) · \(Weekday.summary(group.days)) · próximo \(Self.dateText(group.next))"),
                    badge: nil
                )
            }
        }
        .nebulaCard()
    }

    private func systemRow(kind: PowerEventKind?, title: String, detail: String, badge: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: kind?.systemImage ?? "clock")
                .frame(width: 20)
                .foregroundStyle(theme.accentText)
            Text(title).font(.callout.weight(.medium))
            Text(detail).font(.callout).foregroundStyle(.secondary)
            Spacer()
            if let badge {
                Text(badge)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.surfaceCardHover, in: Capsule())
            }
        }
    }

    /// The Nebula's one-time events folded back into one entry per rule
    /// (same kind + time of day): which weekdays they fall on, and the next one.
    private var nebulaGroups: [(key: String, kind: PowerEventKind, time: String, days: Set<Weekday>, next: Date)] {
        let calendar = Calendar.current
        var groups: [String: (kind: PowerEventKind, time: String, days: Set<Weekday>, next: Date)] = [:]
        for event in manager.nebulaEvents {
            guard let kind = event.kind, let date = event.date, date > Date() else { continue }
            let c = calendar.dateComponents([.hour, .minute, .weekday], from: date)
            let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
            let key = "\(kind.rawValue)-\(time)"
            let day = Weekday(calendarWeekday: c.weekday ?? 1)
            if var existing = groups[key] {
                existing.days.insert(day)
                if date < existing.next { existing.next = date }
                groups[key] = existing
            } else {
                groups[key] = (kind, time, [day], date)
            }
        }
        return groups.map { (key: $0.key, kind: $0.value.kind, time: $0.value.time, days: $0.value.days, next: $0.value.next) }
            .sorted { ($0.time, $0.kind.rawValue) < ($1.time, $1.kind.rawValue) }
    }

    private static func dateText(_ date: Date) -> String {
        L("\(LocalDate.text(date, "EEE dd/MM")) às \(LocalDate.clock(date))")
    }

    private static func relativeText(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Language.current.locale
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: Date())
    }
}
