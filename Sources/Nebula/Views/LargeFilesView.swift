import SwiftUI
import Combine

/// One instance for the whole app: a long search or removal goes on when the
/// user looks at another screen, and coming back shows it as it is.
@MainActor
final class LargeFilesViewModel: ObservableObject {
    static let shared = LargeFilesViewModel(root: FS.home)

    @Published private(set) var files: [LargeFile] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isRemoving = false
    @Published var filter = LargeFilesFilter(minimumSize: 100 * 1_048_576) {
        didSet { if filter != oldValue { filterChanged() } }
    }
    @Published var resultMessage: String?
    @Published private(set) var removalItemName: String?
    @Published private(set) var removalStep = 0
    @Published private(set) var removalTotal = 1

    private let root: URL
    /// The filter the current list was collected with.
    private var scanned: LargeFilesFilter?
    private var scanTask: Task<Void, Never>?
    private var rescanTask: Task<Void, Never>?
    private var removalTask: Task<Void, Never>?
    private var scanID = UUID()
    private var filesRemoved: AnyCancellable?

    init(root: URL) {
        self.root = root
        filesRemoved = NotificationCenter.default.publisher(for: .nebulaFilesRemoved).sink { [weak self] note in
            let urls = note.object as? [URL] ?? []
            MainActor.assumeIsolated { self?.forget(urls) }
        }
    }

    var isBusy: Bool { isScanning || isRemoving }
    var hasScanned: Bool { scanned != nil }
    var minimumMB: Double {
        get { Double(filter.minimumSize / 1_048_576) }
        set { filter.minimumSize = Int64(newValue) * 1_048_576 }
    }

    /// The only files the screen shows, counts and removes.
    var visible: [LargeFile] { filter.visible(in: files) }

    func scanIfNeeded() {
        if scanned == nil { startScan() }
    }

    func startScan() {
        guard !isBusy else { return }
        rescanTask?.cancel()
        let id = UUID()
        scanID = id
        isScanning = true
        let wanted = filter
        scanTask = Task {
            let found = await LargeFilesScanner().scan(
                root: root, minimumSize: wanted.minimumSize, includeLibrary: wanted.includeLibrary
            )
            guard scanID == id else { return }
            isScanning = false
            guard var found else { return }
            // Marks survive a new search, but only on the very same file.
            let marked = Dictionary(uniqueKeysWithValues: files.filter(\.selected).map { ($0.id, $0.stamp) })
            for i in found.indices where marked[found[i].id]?.isUnchanged(since: found[i].stamp) == true {
                found[i].selected = true
            }
            files = found
            scanned = wanted
            // The filter may have been widened while this ran.
            filterChanged()
        }
    }

    /// Keeps the previous list, and brings back the filters it was made with
    /// where the current ones ask for files it doesn't have.
    func stopScan() {
        scanTask?.cancel()
        scanID = UUID()
        isScanning = false
        guard let scanned, filter.needsRescan(after: scanned) else { return }
        filter.minimumSize = max(filter.minimumSize, scanned.minimumSize)
        filter.includeLibrary = filter.includeLibrary && scanned.includeLibrary
        rescanTask?.cancel()
    }

    /// Narrower filters act on the loaded list at once. Wider ones need a new
    /// search, started when the slider rests.
    private func filterChanged() {
        rescanTask?.cancel()
        guard let scanned, !isBusy, filter.needsRescan(after: scanned) else { return }
        rescanTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { self?.startScan() }
        }
    }

    func toggle(_ id: LargeFile.ID) {
        guard let i = files.firstIndex(where: { $0.id == id }) else { return }
        files[i].selected.toggle()
    }

    /// `selected` is what the confirmation showed. Anything a filter hides is
    /// left out even if it got here.
    func remove(_ selected: [LargeFile], permanently: Bool) {
        let selected = filter.visible(in: selected)
        guard !selected.isEmpty, !isBusy else { return }
        rescanTask?.cancel()
        isRemoving = true
        removalStep = 0
        removalTotal = selected.count
        removalItemName = nil
        removalTask = Task {
            let result = await VerifiedRemover().removeLargeFiles(selected, permanently: permanently) { [self] step, total, url in
                self.removalStep = step
                self.removalTotal = total
                self.removalItemName = url.lastPathComponent
            }
            let gone = Set(result.removed)
            forget(result.removed)
            let removed = selected.filter { gone.contains($0.url) }
            isRemoving = false
            resultMessage = FileRemovalWording.result(
                result,
                size: removed.reduce(0) { $0 + $1.size },
                reclaimable: removed.reduce(0) { $0 + $1.reclaimable },
                permanently: permanently
            )
            filterChanged()
        }
    }

    func cancelRemoval() { removalTask?.cancel() }

    /// Drops what left the disk, whichever screen removed it. What failed
    /// keeps its row.
    private func forget(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        files.removeAll { file in urls.contains { FileWalk.isInside(file.url, $0) } }
    }
}

struct LargeFilesView: View {
    @ObservedObject private var model = LargeFilesViewModel.shared
    @State private var pending: PendingRemoval<LargeFile>?
    @State private var deletePermanently = false

    var body: some View {
        let visible = model.visible
        VStack(spacing: 0) {
            filterBar
            Divider()

            if model.isScanning {
                StoppableScanView(text: L("Procurando na sua pasta pessoal…"), onStop: model.stopScan)
            } else if visible.isEmpty {
                EmptyState(
                    systemImage: model.hasScanned ? "line.3.horizontal.decrease" : "doc.badge.gearshape",
                    title: model.hasScanned ? L("Nenhum arquivo com esses filtros") : L("Procure arquivos grandes"),
                    message: model.hasScanned ? L("Diminua o tamanho mínimo ou mude os filtros.") : L("Procura na sua pasta pessoal. Só lê, nada é apagado.")
                ) {
                    if !model.hasScanned { Button(L("Escanear"), action: model.startScan).buttonStyle(.glassProminent) }
                }
            } else {
                Table(visible) {
                    TableColumn("") { file in
                        Toggle("", isOn: Binding(get: { file.selected }, set: { _ in model.toggle(file.id) }))
                            .labelsHidden()
                            .accessibilityLabel(L("Marcar \(file.url.lastPathComponent)"))
                    }.width(24)
                    TableColumn(L("Nome")) { file in
                        HStack(spacing: 8) {
                            AppIconView(url: file.url, size: 18)
                            Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    TableColumn(L("Caminho")) { file in
                        Text(file.url.deletingLastPathComponent().path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            .help(file.url.path)
                    }
                    TableColumn(L("Tipo")) { file in Text(file.kind.title) }
                    TableColumn(L("Tamanho")) { file in Text(ByteFormat.string(file.size)) }
                    TableColumn(L("Último uso")) { file in
                        Text(file.lastUsed.map(RelativeDateFormat.string) ?? L("sem registro"))
                            .foregroundStyle(file.lastUsed == nil ? .secondary : .primary)
                            .help(file.lastUsed == nil ? L("O macOS não registrou quando foi aberto. O filtro usa a data de modificação.") : "")
                    }
                    TableColumn(L("Modificado")) { file in Text(RelativeDateFormat.string(file.modified)) }
                }
                .scrollContentBackground(.hidden)
                .clipped()
            }

            Divider()
            footer(visible)
        }
        .removalOverlay(
            isActive: model.isRemoving,
            title: L("Removendo…"),
            itemName: model.removalItemName,
            step: model.removalStep,
            total: model.removalTotal,
            onCancel: model.cancelRemoval
        )
        .channelToolbar(title: L("Grandes e Antigos")) {
            if model.isScanning {
                Button(action: model.stopScan) { Label(L("Parar"), systemImage: "stop.fill") }
            } else {
                Button(action: model.startScan) { Label(L("Escanear"), systemImage: "arrow.clockwise") }
                    .disabled(model.isRemoving)
            }
        }
        .onAppear { model.scanIfNeeded() }
        .confirmationDialog(
            pending?.title ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { pending in
            Button(FileRemovalWording.confirmButton(permanently: pending.permanently), role: .destructive) {
                model.remove(pending.items, permanently: pending.permanently)
            }
            Button(L("Cancelar"), role: .cancel) {}
        } message: { pending in
            Text(pending.message)
        }
        .alert(L("Remoção"), isPresented: Binding(
            get: { model.resultMessage != nil },
            set: { if !$0 { model.resultMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.resultMessage ?? "")
        }
    }

    // Two rows: at the window's minimum width the five controls don't fit in one.
    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Mínimo: \(Int(model.minimumMB)) MB")).monospacedDigit()
                Slider(value: $model.minimumMB, in: 10...2000, step: 10).frame(width: 180)
                    .accessibilityLabel(L("Tamanho mínimo"))
                Spacer()
                Toggle(L("Incluir Biblioteca"), isOn: $model.filter.includeLibrary)
                    .toggleStyle(.checkbox)
                    .help(L("Procura também em ~/Library, onde os apps guardam seus dados. Apagar arquivos ali pode fazer um app perder dados."))
            }
            HStack {
                Picker(L("Idade"), selection: $model.filter.age) {
                    ForEach(LargeFileAgeFilter.allCases) { Text($0.title).tag($0) }
                }.frame(width: 200)
                Picker(L("Tipo"), selection: $model.filter.kind) {
                    Text(L("Todos os tipos")).tag(FileKind?.none)
                    ForEach(FileKind.allCases) { Text($0.title).tag(FileKind?.some($0)) }
                }.frame(width: 200)
                Spacer()
            }
        }
        .font(.callout)
        .disabled(model.isBusy)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func footer(_ visible: [LargeFile]) -> some View {
        let selected = visible.filter(\.selected)
        let size = selected.reduce(0) { $0 + $1.size }
        let hidden = model.files.filter(\.selected).count - selected.count
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("\(FileRemovalWording.files(visible.count)) · Selecionado: \(selected.count), \(ByteFormat.string(size))"))
                    .font(.callout)
                if hidden > 0 {
                    Text(L("\(hidden) \(hidden == 1 ? L("marcado está escondido") : L("marcados estão escondidos")) pelos filtros e não \(hidden == 1 ? L("será removido") : L("serão removidos"))."))
                        .font(.caption)
                }
            }
            .foregroundStyle(.secondary)
            Spacer()
            Toggle(L("Apagar para sempre"), isOn: $deletePermanently).toggleStyle(.checkbox)
            Button(deletePermanently ? L("Apagar para sempre…") : L("Mover para a Lixeira…")) {
                pending = PendingRemoval(
                    items: selected, size: size,
                    hardLinks: selected.filter(\.isHardLinked).count,
                    permanently: deletePermanently
                )
            }
            .buttonStyle(.glassProminent)
            .disabled(selected.isEmpty || model.isBusy)
        }
        .actionBar()
    }
}
