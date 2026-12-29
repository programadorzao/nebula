import SwiftUI
import AppKit

@MainActor
final class TrashViewModel: ObservableObject {
    @Published var info: TrashInfo?
    @Published var isLoading = false
    /// Why each item that's still here couldn't be deleted or restored.
    @Published var failures: [TrashItem.ID: String] = [:]
    /// How the last action went.
    @Published var message: String?

    @Published var isRemoving = false
    @Published var step = 0
    @Published var total = 1
    @Published var currentName: String?
    private var removal: Task<Void, Never>?

    private let manager = TrashManager()
    private let remover = FileRemover()

    var items: [TrashItem] { info?.items ?? [] }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        let new = await manager.scan()
        info = new
        let present = Set(new.items.map(\.id))
        failures = failures.filter { present.contains($0.key) }
    }

    /// Permanently deletes these items — exactly the ones the user confirmed,
    /// not whatever else got to the Trash in the meantime.
    func delete(_ items: [TrashItem]) {
        guard !isRemoving, !items.isEmpty else { return }
        isRemoving = true
        step = 0; total = items.count; currentName = nil
        message = nil
        for item in items { failures[item.id] = nil }
        removal = Task {
            let result = await remover.deletePermanently(items.map(\.url)) { step, total, url in
                self.step = step; self.total = total; self.currentName = url.lastPathComponent
            }
            for failure in result.failures {
                failures[failure.url.path] = RemovalReason.text(failure.error, url: failure.url)
                // A folder may have been deleted in part before it failed.
                LensStore.shared.contentsChanged(at: failure.url)
            }
            message = Self.summary(result, sizes: Dictionary(uniqueKeysWithValues: items.map { ($0.url, $0.size) }))
            // Not in this task: it may have been cancelled.
            Task { await load(); isRemoving = false }
        }
    }

    func cancel() { removal?.cancel() }

    static func summary(_ result: BulkRemovalResult, sizes: [URL: Int64]) -> String {
        let count = result.succeeded.count
        let size = ByteFormat.string(result.succeeded.reduce(0) { $0 + (sizes[$1] ?? 0) })
        var parts: [String] = []
        if count > 0 || result.failures.isEmpty { parts.append("\(TrashView.count(count)) \(count == 1 ? "apagado" : "apagados") (\(size)).") }
        if result.hasFailures {
            parts.append("\(TrashView.count(result.failures.count)) não \(result.failures.count == 1 ? "pôde ser apagado" : "puderam ser apagados"): o motivo está em cada um.")
        }
        if result.cancelled { parts.append("Você cancelou, e o resto ficou na Lixeira.") }
        return parts.joined(separator: " ")
    }

    func restore(_ item: TrashItem) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Restaurar aqui"
        panel.message = "Escolha para onde vai \"\(item.url.lastPathComponent)\". O macOS não informa aos apps de onde ele saiu."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        failures[item.id] = nil
        message = nil
        Task {
            do {
                let destination = try await manager.restore(item, to: folder)
                // It left the Trash and showed up somewhere else.
                FileRemover.announce(BulkRemovalResult(succeeded: [item.url]))
                LensStore.shared.contentsChanged(at: destination)
                message = destination.lastPathComponent == item.url.lastPathComponent
                    ? "\"\(destination.lastPathComponent)\" foi restaurado em \(folder.path)."
                    : "Já existia um item com esse nome em \(folder.path), então ele foi restaurado como \"\(destination.lastPathComponent)\"."
            } catch {
                failures[item.id] = error is TrashRestoreError ? error.localizedDescription : RemovalReason.text(error, url: item.url)
            }
            await load()
        }
    }
}

struct TrashView: View {
    @StateObject private var model = TrashViewModel()
    @State private var showConfirm = false
    @State private var pendingDelete: TrashItem?

    static func count(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) itens" }

    private var totalText: String { "\(Self.count(model.items.count)), \(ByteFormat.string(model.info?.totalSize ?? 0))" }

    /// Trashes shown besides the Mac's own, so emptying is never a surprise.
    private var diskNames: [String] { Array(Set(model.items.compactMap(\.diskName))).sorted() }

    var body: some View {
        VStack(spacing: 0) {
            if let message = model.message { notice(message, systemImage: "info.circle") }
            if let info = model.info {
                if !info.hasAccess && info.items.isEmpty {
                    noAccessView
                } else {
                    let hidden = (info.hasAccess ? [] : ["Macintosh HD"]) + info.unreadableDisks
                    if !hidden.isEmpty {
                        notice("O macOS não deixou ver a Lixeira de: \(hidden.joined(separator: ", ")).", systemImage: "lock.fill")
                    }
                    if info.items.isEmpty {
                        EmptyState(systemImage: "trash", title: "Lixeira vazia", message: "Nada para esvaziar.")
                    } else {
                        list(info.items)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .removalOverlay(isActive: model.isRemoving, title: "Apagando…", itemName: model.currentName,
                        step: model.step, total: model.total, onCancel: model.cancel)
        .channelToolbar(title: "Lixeira", subtitle: model.items.isEmpty ? nil : totalText) {
            Button { Task { await model.load() } } label: {
                Label("Atualizar", systemImage: "arrow.clockwise")
            }
            .disabled(model.isRemoving || model.isLoading)
            Button("Esvaziar Lixeira") { showConfirm = true }
                .buttonStyle(.glassProminent)
                .disabled(model.items.isEmpty || model.isRemoving || model.isLoading)
        }
        .task {
            DiskWidgetRefresh.start()
            await model.load()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            Task { await model.load() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            Task { await model.load() }
        }
        .confirmationDialog("Apagar para sempre tudo que está na Lixeira (\(totalText))?", isPresented: $showConfirm, titleVisibility: .visible) {
            Button("Esvaziar Lixeira", role: .destructive) { model.delete(model.items) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text((diskNames.isEmpty ? "" : "Inclui a Lixeira de: \(diskNames.joined(separator: ", ")). ") + "Isso não pode ser desfeito.")
        }
        .confirmationDialog(
            pendingDelete.map { "Apagar \"\($0.url.lastPathComponent)\" para sempre?" } ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { item in
            Button("Apagar (\(ByteFormat.string(item.size)))", role: .destructive) { model.delete([item]) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("Isso não pode ser desfeito.")
        }
    }

    private func list(_ items: [TrashItem]) -> some View {
        List(items) { item in
            HStack(spacing: 12) {
                AppIconView(url: item.url, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    if let disk = item.diskName {
                        Text("No disco \(disk)").font(.caption).foregroundStyle(.secondary)
                    }
                    if let reason = model.failures[item.id] {
                        Text("Não deu certo: \(reason)").font(.caption).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Text(ByteFormat.string(item.size)).foregroundStyle(.secondary)
                Button { model.restore(item) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.plain)
                    .help("Restaurar…")
                    .accessibilityLabel("Restaurar \(item.url.lastPathComponent)")
                Button { pendingDelete = item } label: { Image(systemName: "xmark.bin") }
                    .buttonStyle(.plain)
                    .help("Apagar para sempre…")
                    .accessibilityLabel("Apagar \(item.url.lastPathComponent)")
            }
            .contextMenu {
                Button("Restaurar…") { model.restore(item) }
                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Divider()
                Button("Apagar…", role: .destructive) { pendingDelete = item }
            }
        }
        .scrollContentBackground(.hidden)
        .clipped()
    }

    private func notice(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
    }

    private var noAccessView: some View {
        EmptyState(
            systemImage: "lock.fill",
            title: "Sem Acesso Total ao Disco",
            message: "O macOS só mostra o que tem na Lixeira para apps com essa permissão. Sem ela, o Nebula não sabe o que tem dentro."
        ) {
            Button("Abrir Ajustes do Sistema") { SystemSettings.openFullDiskAccess() }
                .buttonStyle(.glassProminent)
            Text("\(SystemSettings.fullDiskAccessSteps) Depois toque em Atualizar aqui.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Atualizar") { Task { await model.load() } }
        }
    }
}
