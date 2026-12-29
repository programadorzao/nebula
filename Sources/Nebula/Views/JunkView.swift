import SwiftUI

struct JunkView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var model = JunkStore.shared
    @State private var showOptions = false
    @State private var foldersBeforeOptions: [URL] = []
    @State private var showConfirm = false
    @State private var deletePermanently = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.isScanning {
                scanProgress
            } else if !model.hasVisibleItems {
                EmptyState(
                    systemImage: model.scannedAt == nil ? "sparkles" : "checkmark",
                    title: model.scannedAt == nil ? L("Ainda não escaneado") : L("Nada para limpar"),
                    message: model.scannedAt == nil ? L("O escaneamento só lê o disco. Nada é apagado.") : L("Nenhum lixo do sistema encontrado.")
                ) {
                    Button(L("Escanear")) { model.startScan() }.buttonStyle(.glassProminent)
                }
            } else {
                // Plain List's "sticky section header" behavior on macOS is
                // inconsistent/undocumented for .inset style — what actually
                // guarantees a pinned header while its section scrolls is
                // LazyVStack(pinnedViews: .sectionHeaders), the real SwiftUI
                // mechanism built for exactly this, so this replaces the List
                // entirely instead of hoping the List does it too.
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(model.categories) { category in
                            if !category.visibleItems.isEmpty {
                                Section {
                                    ForEach(category.visibleItems.sorted { $0.size > $1.size }) { item in
                                        itemRow(item)
                                            .padding(.horizontal, 20)
                                            .padding(.vertical, 6)
                                        Divider().padding(.leading, 20)
                                    }
                                    Text(category.kind.summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 20)
                                        .padding(.vertical, 8)
                                } header: {
                                    HStack {
                                        Text(category.kind.title)
                                        Spacer()
                                        Text(ByteFormat.string(category.totalSize)).foregroundStyle(.secondary)
                                    }
                                    .pinnedHeader()
                                }
                            }
                        }
                    }
                }
                .clipped()
            }

            footer
        }
        .removalOverlay(
            isActive: model.isCleaning,
            title: L("Limpando…"),
            itemName: model.cleaningItemName,
            step: model.cleaningStep,
            total: model.cleaningTotal,
            onCancel: { model.cancelClean() }
        )
        .channelToolbar(title: L("Lixo do Sistema"), subtitle: subtitle) {
            Button {
                foldersBeforeOptions = model.projectFolders
                showOptions = true
            } label: {
                Label(L("Pastas de projetos e nunca remover"), systemImage: "folder.badge.gearshape")
            }
            .disabled(model.isCleaning)
            Button { model.startScan() } label: {
                Label(L("Escanear novamente"), systemImage: "arrow.clockwise")
            }
            .disabled(model.isScanning || model.isCleaning)
        }
        .onAppear { model.prepareForReview() }
        .sheet(isPresented: $showOptions, onDismiss: {
            if model.projectFolders != foldersBeforeOptions { model.startScan() }
        }) {
            JunkOptionsView(store: model)
        }
        .confirmationDialog(
            deletePermanently ? L("Apagar permanentemente estes itens?") : L("Mover estes itens para a Lixeira?"),
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            Button(deletePermanently ? L("Apagar permanentemente") : L("Mover para a Lixeira"), role: .destructive) {
                model.clean(permanently: deletePermanently)
            }
            Button(L("Cancelar"), role: .cancel) {}
        } message: {
            Text(deletePermanently ? L("Isso não pode ser desfeito.") : L("Você pode recuperar tudo até esvaziar a Lixeira. O espaço só volta depois de esvaziar."))
        }
        .alert(item: $model.resultAlert) { result in
            Alert(title: Text(result.title), message: Text(result.message), dismissButton: .default(Text("OK")))
        }
    }

    private var subtitle: String? {
        guard !model.isScanning, let date = model.scannedAt else { return nil }
        return L("Escaneado às \(LocalDate.clock(date))")
    }

    private var scanProgress: some View {
        VStack(spacing: 12) {
            ScanningOrbView(size: 72)
            UsageBar(fraction: Double(model.scanStep) / Double(max(model.scanTotal, 1)))
                .frame(maxWidth: 260)
                .accessibilityLabel(L("Progresso"))
            Text(model.scanningCategory ?? L("Escaneando…")).font(.callout)
            Text(L("Etapa \(model.scanStep) de \(model.scanTotal)")).font(.caption).foregroundStyle(.secondary)
            Button(L("Cancelar")) { model.cancelScan() }
                .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        let selected = model.totals.selected
        return HStack {
            Text(L("Selecionado: \(ByteFormat.string(selected))")).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Toggle(L("Apagar permanentemente"), isOn: $deletePermanently).toggleStyle(.checkbox)
            Button(L("Limpar selecionados")) { showConfirm = true }
                .buttonStyle(.glassProminent)
                .disabled(selected == 0 || model.isCleaning || model.isScanning)
        }
        .actionBar()
    }

    private func itemRow(_ item: JunkItem) -> some View {
        HStack {
            Toggle(isOn: Binding(
                get: { item.selected },
                set: { _ in model.toggle(item) }
            )) {
                VStack(alignment: .leading) {
                    HStack(spacing: 6) {
                        Text(item.name)
                        if item.appIsOpen {
                            StatusPill(text: L("app aberto"), tint: .orange)
                                .help(L("Feche o app antes de limpar o cache dele"))
                        }
                    }
                    Text(item.url.path).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .toggleStyle(.checkbox)
            Spacer()
            Text(ByteFormat.string(item.size)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button(L("Nunca remover")) { model.setNeverRemove(item.key, true) }
            Button(L("Mostrar no Finder")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }
}
