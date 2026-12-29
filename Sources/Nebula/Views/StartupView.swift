import SwiftUI
import AppKit

@MainActor
final class StartupViewModel: ObservableObject {
    @Published var agents: [StartupItem] = []
    @Published var loginItems: [StartupItem] = []
    @Published var isLoading = false
    /// Apart from `isLoading`: the first time, this one waits for the user to
    /// answer the Automation prompt, and the agents shouldn't wait with it.
    @Published var isLoadingLoginItems = false
    @Published var loginItemsProblem: String?
    @Published var stateProblem: String?
    @Published var busyItem: StartupItem.ID?
    @Published var errorMessage: String?

    private let scanner = StartupItemsScanner()

    func load() async {
        guard !isLoadingLoginItems else { return }
        isLoading = agents.isEmpty
        isLoadingLoginItems = true
        await loadAgents()
        isLoading = false
        await loadLoginItems()
        isLoadingLoginItems = false
    }

    private func loadAgents() async {
        let result = await scanner.scanAgents()
        agents = result.items
        stateProblem = result.problem
    }

    private func loadLoginItems() async {
        do {
            loginItems = try await scanner.scanLoginItems()
            loginItemsProblem = nil
        } catch {
            loginItems = []
            loginItemsProblem = error.localizedDescription
        }
    }

    func setEnabled(_ enabled: Bool, _ item: StartupItem) async {
        guard busyItem == nil else { return }
        busyItem = item.id
        defer { busyItem = nil }
        do { try await scanner.setEnabled(enabled, item) }
        catch { errorMessage = error.localizedDescription }
        // Also after an error: part of the change may have happened.
        await loadAgents()
    }

    func removeLoginItem(_ item: StartupItem) async {
        guard busyItem == nil else { return }
        busyItem = item.id
        defer { busyItem = nil }
        do {
            try await scanner.removeLoginItem(item)
            await loadLoginItems()
        } catch { errorMessage = error.localizedDescription }
    }
}

struct StartupView: View {
    @StateObject private var model = StartupViewModel()
    @State private var itemToRemove: StartupItem?

    var body: some View {
        VStack(spacing: 0) {
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // LazyVStack(pinnedViews:) instead of List — see JunkView for
                // why: it's the mechanism that actually guarantees a pinned
                // section header while its content scrolls.
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        section(.loginItem, items: model.loginItems, note: loginItemsNote)
                        section(.agent, items: model.agents.filter { $0.kind == .agent }, note: model.stateProblem)
                        section(.service, items: model.agents.filter { $0.kind == .service },
                                note: L("Valem para o Mac inteiro. Só dá para mudar nos Ajustes, com senha de administrador."))
                    }
                }
                .clipped()
            }
        }
        .channelToolbar(title: L("Itens de Login"), subtitle: L("O que inicia com o Mac")) {
            Button { openLoginItemsSettings() } label: {
                Label(L("Abrir Ajustes de Itens de Início"), systemImage: "gear")
            }
            .help(L("Abrir Ajustes de Itens de Início"))
            Button { Task { await model.load() } } label: {
                Label(L("Atualizar"), systemImage: "arrow.clockwise")
            }
            .disabled(model.isLoadingLoginItems)
        }
        .task { await model.load() }
        .confirmationDialog(
            L("Remover \(itemToRemove?.name ?? "") dos itens de login?"),
            isPresented: Binding(get: { itemToRemove != nil }, set: { if !$0 { itemToRemove = nil } }),
            titleVisibility: .visible,
            presenting: itemToRemove
        ) { item in
            Button(L("Remover"), role: .destructive) { Task { await model.removeLoginItem(item) } }
            Button(L("Cancelar"), role: .cancel) {}
        } message: { _ in
            Text(L("O app continua instalado, só deixa de abrir sozinho. Para ter de volta, adicione de novo nos Ajustes de Itens de Início."))
        }
        .alert(L("Atenção"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var loginItemsNote: String? {
        if model.isLoadingLoginItems && model.loginItems.isEmpty { return L("Procurando… O macOS pode pedir permissão para o Nebula usar o System Events.") }
        return model.loginItemsProblem ?? (model.loginItems.isEmpty ? L("Nenhum app abre no login.") : nil)
    }

    @ViewBuilder
    private func section(_ kind: StartupItemKind, items: [StartupItem], note: String?) -> some View {
        if !items.isEmpty || note != nil {
            Section {
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                }
                ForEach(items) { item in
                    row(item)
                    Divider().padding(.leading, 20)
                }
            } header: {
                Text(kind.title)
                    .pinnedHeader()
            }
        }
    }

    private func row(_ item: StartupItem) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(item.name)
                if let path = item.plistURL?.path ?? item.path {
                    Text(path).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            if item.isIgnored {
                Text(L("Sem identificador, o macOS ignora")).font(.caption).foregroundStyle(.secondary)
            } else if item.kind != .loginItem {
                StatusPill(text: item.enabled ? L("ligado") : L("desligado"), tint: item.enabled ? .green : .secondary)
            }
            if model.busyItem == item.id {
                ProgressView().controlSize(.small)
            } else if item.kind == .loginItem {
                Button(L("Remover")) { itemToRemove = item }.disabled(model.busyItem != nil)
            } else if item.kind == .agent && !item.isIgnored {
                Button(item.enabled ? L("Desligar") : L("Ligar")) {
                    Task { await model.setEnabled(!item.enabled, item) }
                }
                .disabled(model.busyItem != nil)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }

    private func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
