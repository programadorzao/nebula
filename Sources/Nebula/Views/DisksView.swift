import SwiftUI
import AppKit

@MainActor
final class DisksViewModel: ObservableObject {
    @Published var volumes: [DiskVolume]?

    struct Message { let text: String; let isError: Bool }
    /// How the last action went. Kept apart from the rows: after an eject,
    /// the disk's own row is gone.
    @Published var message: Message?

    @Published var ejecting: Set<DiskVolume.ID> = []
    @Published var searching: DiskVolume.ID?
    /// Found and waiting for the user to confirm.
    @Published var leftovers: Leftovers?
    struct Leftovers { let volume: DiskVolume; let found: DiskLeftovers.Found }

    @Published var isCleaning = false
    @Published var step = 0
    @Published var total = 1
    @Published var currentName: String?

    private var search: Task<Void, Never>?
    private var cleaning: Task<Void, Never>?
    private let scanner = DisksScanner()
    private let remover = FileRemover()

    func load() async {
        volumes = await scanner.scan()
    }

    func eject(_ volume: DiskVolume) {
        guard ejecting.insert(volume.id).inserted else { return }
        if searching == volume.id { cancelSearch() }
        message = nil
        Task {
            switch await scanner.eject(volume) {
            case .ejected(let others) where others.isEmpty:
                message = Message(text: L("\"\(volume.name)\" foi ejetado: pode desconectar."), isError: false)
            case .ejected(let others):
                message = Message(text: L("\"\(volume.name)\" foi ejetado, mas o mesmo disco ainda tem \(others.joined(separator: ", ")). Ejete também antes de desconectar."), isError: false)
            case .failed(let reason):
                message = Message(text: L("Não deu para ejetar \"\(volume.name)\". \(reason)"), isError: true)
            }
            ejecting.remove(volume.id)
            await load()
        }
    }

    // MARK: Leftovers

    /// Looks first; nothing is deleted until the user sees how much it is.
    func findLeftovers(on volume: DiskVolume) {
        cancelSearch()
        searching = volume.id
        message = nil
        let work = Task.detached { DiskLeftovers.find(on: volume.url) }
        search = Task {
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, let found else { return }
            searching = nil
            if found.files.isEmpty {
                message = Message(text: L("\"\(volume.name)\" não tem arquivos .DS_Store nem ._ para limpar."), isError: false)
            } else {
                leftovers = Leftovers(volume: volume, found: found)
            }
        }
    }

    func cancelSearch() {
        search?.cancel()
        searching = nil
    }

    func clean(_ target: Leftovers) {
        guard !isCleaning else { return }
        isCleaning = true
        step = 0; total = target.found.files.count; currentName = nil
        cleaning = Task {
            let files = await Task.detached { target.found.files.filter(DiskLeftovers.isLeftover) }.value
            let result = await remover.deletePermanently(files) { step, total, url in
                self.step = step; self.total = total; self.currentName = url.lastPathComponent
            }
            message = Self.summary(result, on: target.volume.name)
            isCleaning = false
            Task { await load() }
        }
    }

    func cancelCleaning() { cleaning?.cancel() }

    private static func summary(_ result: BulkRemovalResult, on disk: String) -> Message {
        var text = L("\(files(result.succeeded.count)) \(result.succeeded.count == 1 ? L("apagado") : L("apagados")) de \"\(disk)\".")
        if let first = result.failures.first {
            text += L(" \(files(result.failures.count)) não: \(first.url.lastPathComponent) \(RemovalReason.text(first.error, url: first.url))")
        }
        if result.cancelled { text += L(" Você cancelou antes do fim.") }
        return Message(text: text, isError: result.hasFailures)
    }

    static func files(_ n: Int) -> String { n == 1 ? L("1 arquivo") : L("\(n) arquivos") }
}

struct DisksView: View {
    @StateObject private var model = DisksViewModel()

    var body: some View {
        Group {
            if let volumes = model.volumes {
                ChannelPage(spacing: 14) {
                    if let message = model.message {
                        NoticeCard(systemImage: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                                   tint: message.isError ? .orange : .green, title: message.text)
                    }
                    ForEach(volumes) { row(for: $0).nebulaCard(padding: 18) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .removalOverlay(isActive: model.isCleaning, title: L("Limpando…"), itemName: model.currentName,
                        step: model.step, total: model.total, onCancel: model.cancelCleaning)
        .channelToolbar(title: L("Discos")) {
            Button { Task { await model.load() } } label: {
                Label(L("Atualizar"), systemImage: "arrow.clockwise")
            }
        }
        .task {
            DiskWidgetRefresh.start()
            await model.load()
        }
        .onDisappear { model.cancelSearch() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            Task { await model.load() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            Task { await model.load() }
        }
        .confirmationDialog(
            model.leftovers.map { L("Apagar \(DisksViewModel.files($0.found.files.count)) (\(ByteFormat.string($0.found.size))) de \"\($0.volume.name)\"?") } ?? "",
            isPresented: Binding(get: { model.leftovers != nil }, set: { if !$0 { model.leftovers = nil } }),
            titleVisibility: .visible,
            presenting: model.leftovers
        ) { target in
            Button(L("Apagar"), role: .destructive) { model.clean(target) }
            Button(L("Cancelar"), role: .cancel) {}
        } message: { _ in
            Text(L("São só arquivos .DS_Store e ._, que o macOS cria de novo quando usa o disco. Guardam detalhes como posição de ícones, etiquetas e ícones personalizados, que podem se perder. Eles são apagados direto, sem passar pela Lixeira."))
        }
    }

    private func row(for volume: DiskVolume) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                UsageRing(fraction: volume.space.usedFraction, size: 84)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Image(systemName: volume.isInternal ? "internaldrive" : "externaldrive").foregroundStyle(.secondary)
                        Text(volume.name).font(.headline)
                        if volume.isRemovable { StatusPill(text: L("removível")) }
                    }
                    Text(L("\(ByteFormat.string(volume.space.free)) livres"))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text(volume.detailText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.ejecting.contains(volume.id) {
                    ProgressView().controlSize(.small)
                    Text(L("Ejetando…")).font(.callout).foregroundStyle(.secondary)
                } else if volume.canEject {
                    Button { model.eject(volume) } label: { Label(L("Ejetar"), systemImage: "eject.fill") }
                        .disabled(model.isCleaning)
                }
            }

            if !volume.isInternal {
                Divider()
                HStack {
                    Text(L("Arquivos .DS_Store e ._ que o macOS espalha no disco"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if model.searching == volume.id {
                        ProgressView().controlSize(.small)
                        Button(L("Cancelar")) { model.cancelSearch() }
                    } else {
                        Button(L("Limpar…")) { model.findLeftovers(on: volume) }
                            .disabled(model.isCleaning || model.ejecting.contains(volume.id))
                    }
                }
            }
        }
    }
}
