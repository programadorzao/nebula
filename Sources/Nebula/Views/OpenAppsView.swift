import SwiftUI
import AppKit

/// "Apps abertos": what is open, how much it uses, and how to close it.
struct OpenAppsView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @StateObject private var model = OpenAppsModel()
    @State private var toForce: OpenApp?
    @State private var toEnd: OpenApp?

    var body: some View {
        Group {
            if let apps = model.apps {
                ChannelPage {
                    if let message = model.message {
                        NoticeCard(systemImage: "exclamationmark.triangle.fill", title: message) { EmptyView() }
                    }
                    hero(apps)
                    list(apps)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .channelToolbar(title: L("Apps abertos"), subtitle: L("Veja o que está pesando e feche o que não precisa."))
        .task {
            await model.refresh()
            // The second reading, which brings the processor, comes sooner.
            try? await Task.sleep(for: .seconds(1))
            await model.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if Self.isOnScreen { await model.refresh() }
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            Task { await model.refresh() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            Task { await model.refresh() }
        }
        .confirmationDialog(L("Forçar o \(toForce?.name ?? "app") a fechar?"), isPresented: Binding(get: { toForce != nil }, set: { if !$0 { toForce = nil } }),
                            titleVisibility: .visible, presenting: toForce) { app in
            Button(L("Forçar"), role: .destructive) { model.force(app) }
            Button(L("Cancelar"), role: .cancel) {}
        } message: { _ in
            Text(L("Ele fecha na hora, sem perguntar nada. O que não foi salvo se perde."))
        }
        .confirmationDialog(L("Fechar \(toEnd?.name ?? L("o processo"))?"), isPresented: Binding(get: { toEnd != nil }, set: { if !$0 { toEnd = nil } }),
                            titleVisibility: .visible, presenting: toEnd) { process in
            Button(L("Fechar"), role: .destructive) { model.close(process) }
            Button(L("Cancelar"), role: .cancel) {}
        } message: { _ in
            Text(L("Não é um app, então ele não pergunta se você quer salvar. O que ele estiver fazendo para."))
        }
    }

    /// No readings while the window is hidden, minimized or fully covered.
    private static var isOnScreen: Bool {
        NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && $0.occlusionState.contains(.visible) }
    }

    // MARK: - Hero

    private func hero(_ apps: [OpenApp]) -> some View {
        let heaviest = apps.max { $0.memory < $1.memory }
        let open = apps.filter { $0.kind == .window }.count
        let details = [
            open == 1 ? L("1 app aberto") : L("\(open) apps abertos"),
            heaviest.map { L("o que mais pesa é \($0.name), com \(Self.memoryText($0.memory))") },
        ].compactMap { $0 }.joined(separator: " · ")
        let title = model.memory.map { L("\(Self.memoryText($0.used)) de \(Self.memoryText($0.total))") } ?? L("Memória")
        return HeroCard(eyebrow: L("Memória em uso"), title: title, details: [details], info: .openApps) {
            GlossyOrb(systemImage: "memorychip", size: 76)
        } trailing: { EmptyView() }
    }

    // MARK: - List

    private func list(_ apps: [OpenApp]) -> some View {
        let windows = apps.filter { $0.kind == .window }, background = apps.filter { $0.kind == .background }
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionTitle(L("Abertos agora"), info: .closingApps)
                    Spacer()
                    Text(L("Ordenar por")).font(.callout).foregroundStyle(.secondary)
                    Picker(L("Ordenar por"), selection: $model.sort) {
                        ForEach(OpenAppSort.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if windows.isEmpty {
                    Text(L("Nenhum app aberto além do Nebula.")).font(.callout).foregroundStyle(.secondary)
                }
                ForEach(windows) { row($0) }
            }
            .nebulaCard()

            let processes = apps.filter { $0.kind == .process }
            if !processes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(L("Processos pesados"), info: .heavyProcesses)
                    ForEach(processes) { row($0) }
                }
                .nebulaCard()
            }

            if !background.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(L("Em segundo plano"), info: .backgroundApps)
                    ForEach(background) { row($0) }
                }
                .nebulaCard()
            }
        }
        .onHover { model.keepsOrder = $0 }
    }

    private func row(_ app: OpenApp) -> some View {
        let isClosing = model.closing[app.pid] != nil
        let refused = model.refused(app)
        return HStack(spacing: 12) {
            Group {
                if let icon = app.icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: app.kind == .process ? "terminal" : "app").font(.title2).foregroundStyle(theme.accentText)
                }
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.callout.weight(.medium)).lineLimit(1)
                Text(refused ? refusedText(app) : openedText(app))
                    .font(.caption)
                    .foregroundStyle(refused ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            number(Self.memoryText(app.memory), L("memória"), width: 84)
            number(app.cpu.map { "\(Int($0.rounded()))%" } ?? "…", L("processador"), width: 76)
            HStack(spacing: 8) {
                if isClosing && !refused {
                    ProgressView().controlSize(.small)
                    Text(L("Fechando…")).font(.callout).foregroundStyle(.secondary)
                } else {
                    if refused && app.kind != .process {
                        Button(L("Mostrar")) { model.show(app) }
                    } else if app.kind == .process {
                        Button(L("Fechar")) { toEnd = app }
                            .help(L("Pede para o processo terminar. Pede confirmação."))
                    } else {
                        Button(L("Fechar")) { model.close(app) }
                            .help(L("Fecha normalmente. Se tiver algo para salvar, o app pergunta."))
                    }
                    Button(L("Forçar")) { toForce = app }
                        .help(L("Para quando o app travou. Pede confirmação."))
                }
            }
            .buttonStyle(.bordered)
            .frame(width: 164, alignment: .trailing)
        }
        .padding(10)
        .background(theme.surfaceCardHover, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func number(_ value: String, _ label: String, width: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value).font(.callout.monospacedDigit().weight(.medium))
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(width: width, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }

    private func refusedText(_ app: OpenApp) -> String {
        app.kind == .process ? L("Não fechou. Se quiser mesmo, force.") : L("Não fechou. Pode estar perguntando se você quer salvar.")
    }

    private func openedText(_ app: OpenApp) -> String {
        let time = app.openedAt.map { L("aberto há \(WatchedProcess.durationText(Date().timeIntervalSince($0)))") }
        return [app.detail, time].compactMap { $0 }.joined(separator: " · ")
    }

    /// Memory counts in powers of two, unlike disks: a 16 GB Mac says 16 GB.
    private static func memoryText(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .memory).locale(Language.current.locale))
    }
}
