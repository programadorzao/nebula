import SwiftUI

/// Where the user says which folders hold projects, and sees (and undoes)
/// what was marked as "nunca remover".
struct JunkOptionsView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: JunkStore
    @State private var refusal: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    foldersSection
                    neverRemoveSection
                }
                .padding(20)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("Concluído")) { dismiss() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 480)
    }

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Pastas de projetos")).font(.headline)
            Text(L("O Nebula procura nelas o que um build recria: node_modules, .build, .next, .turbo, target e parecidos."))
                .font(.caption).foregroundStyle(.secondary)

            if store.projectFolders.isEmpty {
                Text(L("Nenhuma pasta escolhida.")).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.projectFolders, id: \.self) { folder in
                row(folder.path, note: FS.exists(folder) ? nil : L("não encontrada"), action: L("Tirar da lista")) {
                    store.removeProjectFolder(folder)
                }
            }

            HStack {
                Button(L("Escolher pasta…"), action: choose)
                let suggestions = store.preferences.suggestedFolders
                if !suggestions.isEmpty {
                    Menu(L("Sugestões")) {
                        ForEach(suggestions, id: \.self) { folder in
                            Button(folder.lastPathComponent) { refusal = store.addProjectFolders([folder]) }
                        }
                    }
                    .fixedSize()
                }
            }
            if let refusal {
                Text(refusal).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var neverRemoveSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Nunca remover")).font(.headline)
            Text(L("Estes itens não aparecem na lista nem entram na limpeza. Para incluir um, clique nele com o botão direito."))
                .font(.caption).foregroundStyle(.secondary)
            if store.neverRemove.isEmpty {
                Text(L("Nenhum item por enquanto.")).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.neverRemove.sorted(), id: \.self) { path in
                row(path, note: nil, action: L("Voltar a mostrar")) { store.setNeverRemove(path, false) }
            }
        }
    }

    private func row(_ path: String, note: String?, action: String, perform: @escaping () -> Void) -> some View {
        HStack {
            Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).help(path)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button(action, action: perform).controlSize(.small)
        }
        .padding(10)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("Usar pasta")
        panel.message = L("Escolha as pastas onde ficam seus projetos.")
        guard panel.runModal() == .OK else { return }
        refusal = store.addProjectFolders(panel.urls)
    }
}
