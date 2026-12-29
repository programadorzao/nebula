import SwiftUI

/// "Acordado até terminar": picks an app or a command and keeps the Mac
/// awake until it ends.
struct AwakeUntilDoneCard: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var awake = AwakeController.shared
    @State private var commands: [WaitCandidate] = []
    @State private var apps: [WaitingApp] = []
    @State private var search = ""
    @State private var maxHours = 0
    @State private var isLoading = false

    private var shownCommands: [WaitCandidate] { commands.filter { $0.matches(search) } }
    private var shownApps: [WaitingApp] { apps.filter { $0.candidate.matches(search) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SectionTitle("Até algo terminar", info: .untilDone)
                Spacer()
                if isLoading { ProgressView().controlSize(.small) }
                Button("Atualizar", systemImage: "arrow.clockwise") { Task { await reload() } }
                    .buttonStyle(.bordered)
                    .disabled(isLoading)
            }
            TextField("Buscar app ou comando", text: $search)
                .textFieldStyle(.roundedBorder)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if !shownCommands.isEmpty {
                        sectionTitle("Comandos em andamento")
                        ForEach(shownCommands) { row($0, icon: nil) }
                    }
                    if !shownApps.isEmpty {
                        sectionTitle("Apps abertos")
                        ForEach(shownApps) { row($0.candidate, icon: $0.icon) }
                    }
                    if shownCommands.isEmpty && shownApps.isEmpty && !isLoading {
                        Text(search.isEmpty ? "Nada em andamento agora." : "Nada encontrado para \"\(search)\".")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 250)

            options
        }
        .nebulaCard()
        .task { await reload() }
        // What ended leaves the list.
        .onChange(of: awake.process) { Task { await reload() } }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func row(_ candidate: WaitCandidate, icon: NSImage?) -> some View {
        let waiting = awake.process == candidate.process
        return HStack(spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "terminal").foregroundStyle(theme.accentText)
                }
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.process.name).font(.callout.weight(.medium)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(candidate.description(at: context.date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            if waiting {
                Button("Parar de esperar") { awake.stop() }.buttonStyle(.bordered)
            } else {
                Button(candidate.process.isApp ? "Esperar fechar" : "Esperar terminar") {
                    awake.start(untilDone: candidate.process, maxMinutes: maxHours == 0 ? nil : maxHours * 60)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .background(waiting ? theme.accentColor.opacity(0.35) : theme.surfaceCardHover,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Options

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Tempo máximo")
                Picker("", selection: $maxHours) {
                    Text("sem máximo").tag(0)
                    ForEach([1, 2, 4, 8, 12, 24], id: \.self) { Text("no máximo \($0) h").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(awake.process != nil)
                .help(awake.process == nil ? "Vale para a próxima espera." : "Escolha antes de começar a esperar.")
                Spacer()
                Text("E depois")
                Picker("", selection: $awake.afterProcess) {
                    ForEach(AwakeAfter.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            HStack(spacing: 10) {
                Text("Avisar com uma notificação do macOS")
                Spacer()
                Toggle("", isOn: Binding(get: { awake.notifiesWhenDone }, set: { awake.setNotifiesWhenDone($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if awake.notificationsDenied {
                Text("O macOS não permitiu. Libere o Nebula em Ajustes do Sistema, Notificações, e ligue aqui de novo.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let afterText {
                Text(afterText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private var afterText: String? {
        switch awake.afterProcess {
        case .nothing: return nil
        case .screensOff: return "As telas só apagam se terminar mesmo, não quando o tempo máximo acaba."
        case .sleep: return "Antes de dormir, aparece uma contagem de 60 segundos que dá para cancelar. Se o tempo máximo acabar antes, o Mac não é posto para dormir."
        }
    }

    private func reload() async {
        guard !isLoading else { return }
        isLoading = true
        commands = await Task.detached { WaitCandidates.commands(from: ProcessTable.all()) }.value
        apps = WaitingApp.all()
        isLoading = false
    }
}
