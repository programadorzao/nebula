import SwiftUI

/// Agendamento: the days the rules stay quiet (pause, holidays, single days).
struct PowerSkipsCard: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject var manager: PowerScheduleManager
    @State private var dayToSkip = Date()

    private var dateRange: ClosedRange<Date> {
        let today = Calendar.current.startOfDay(for: Date())
        return today...CalendarDay(today).adding(days: PowerSkipOptions.horizon - 1).date
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Pausas e feriados", info: .skips)

            row("Pausar até", detail: pauseDetail, isOn: paused) {
                if manager.skips.pausedUntil != nil {
                    DatePicker("", selection: pauseEnd, in: dateRange, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                }
            }
            row("Pular feriados nacionais", detail: holidayDetail, isOn: $manager.skips.skipHolidays) { EmptyView() }

            HStack(spacing: 10) {
                Text("Pular um dia").font(.callout.weight(.medium))
                Spacer()
                DatePicker("", selection: $dayToSkip, in: dateRange, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                Button(CalendarDay(dayToSkip) == .today ? "Pular hoje" : "Pular esse dia") {
                    manager.skips.skippedDays.insert(CalendarDay(dayToSkip))
                }
                .buttonStyle(.glass)
                .disabled(manager.skips.skippedDays.contains(CalendarDay(dayToSkip)))
            }

            ForEach(manager.skips.current().skippedDays.sorted(), id: \.self) { day in
                HStack(spacing: 10) {
                    Image(systemName: "calendar.badge.minus").foregroundStyle(theme.accentText)
                    Text(Self.dayText(day)).font(.callout)
                    Spacer()
                    Button("Não pular") { manager.skips.skippedDays.remove(day) }
                        .buttonStyle(.glass)
                }
            }

            Text("Num dia pulado, nenhuma regra roda. As mudanças daqui só valem depois de Salvar, que pede a senha de administrador uma vez para tudo.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .nebulaCard()
    }

    private func row<Extra: View>(_ title: String, detail: String, isOn: Binding<Bool>, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            extra()
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }

    // MARK: - Pause

    private var paused: Binding<Bool> {
        Binding(
            get: { manager.skips.pausedUntil != nil },
            set: { manager.skips.pausedUntil = $0 ? CalendarDay.today.adding(days: 7) : nil }
        )
    }

    private var pauseEnd: Binding<Date> {
        Binding(
            get: { (manager.skips.pausedUntil ?? .today).date },
            set: { manager.skips.pausedUntil = CalendarDay($0) }
        )
    }

    private var pauseDetail: String {
        guard let last = manager.skips.pausedUntil else { return "Férias, viagem: as regras param e voltam sozinhas." }
        return "Nenhuma regra roda até \(Self.dayText(last)), inclusive. Voltam no dia seguinte."
    }

    // MARK: - Holidays

    private var holidayDetail: String {
        let today = CalendarDay.today
        let next = BrazilianHolidays.between(today, and: today.adding(days: PowerSkipOptions.horizon)).first
        let nextText = next.map { "Próximo: \($0.name), \(Self.dayText($0.day))." } ?? ""
        return "\(nextText) Carnaval, Corpus Christi e feriados locais não entram."
    }

    static func dayText(_ day: CalendarDay) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "EEE dd/MM/yyyy"
        return f.string(from: day.date)
    }
}
