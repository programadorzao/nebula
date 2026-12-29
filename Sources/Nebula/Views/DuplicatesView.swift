import SwiftUI
import AppKit
import Combine

/// One instance for the whole app: a long search or removal goes on when the
/// user looks at another screen, and coming back shows it as it is.
@MainActor
final class DuplicatesViewModel: ObservableObject {
    static let shared = DuplicatesViewModel()

    @Published private(set) var folders: [URL] = []
    @Published private(set) var groups: [DuplicateGroup] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isRemoving = false
    @Published private(set) var scanProgress = ""
    @Published private(set) var skippedSummary: String?
    /// The list on screen doesn't match the folders or options chosen now.
    @Published private(set) var needsScan = false
    @Published private(set) var hasScanned = false
    @Published var includeSkipped = false { didSet { if includeSkipped != oldValue { needsScan = true } } }
    @Published var keepRule: DuplicateKeepRule = .oldest {
        didSet { for i in groups.indices { groups[i].apply(keepRule) } }
    }
    @Published var resultMessage: String?
    @Published private(set) var removalItemName: String?
    @Published private(set) var removalStep = 0
    @Published private(set) var removalTotal = 1

    private var scanTask: Task<Void, Never>?
    private var removalTask: Task<Void, Never>?
    private var scanID = UUID()
    private var filesRemoved: AnyCancellable?

    init() {
        filesRemoved = NotificationCenter.default.publisher(for: .nebulaFilesRemoved).sink { [weak self] note in
            let urls = note.object as? [URL] ?? []
            MainActor.assumeIsolated { self?.forget(urls) }
        }
    }

    var isBusy: Bool { isScanning || isRemoving }
    var removals: [DuplicateRemoval] { groups.flatMap(\.removals) }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        guard !isBusy else { return }
        for url in urls.map(FileWalk.canonical) where !folders.contains(url) {
            folders.append(url)
            needsScan = true
        }
    }

    func removeFolder(_ url: URL) {
        guard !isBusy else { return }
        folders.removeAll { $0 == url }
        groups = groups.compactMap { group in
            group.filteringPaths(rule: keepRule) { path in folders.contains { FileWalk.isInside(path, $0) } }
        }
        if folders.isEmpty { needsScan = false; hasScanned = false; skippedSummary = nil }
    }

    func startScan() {
        guard !folders.isEmpty, !isBusy else { return }
        let id = UUID()
        scanID = id
        isScanning = true
        scanProgress = L("Procurando arquivos…")
        let roots = folders, includeSkipped = includeSkipped
        scanTask = Task {
            // A finder per scan: if a stopped one is stuck on a slow disk, the
            // next doesn't wait for it.
            let scan = await DuplicateFinder().scan(roots: roots, includeSkipped: includeSkipped) { text in
                Task { @MainActor in
                    if self.scanID == id { self.scanProgress = text }
                }
            }
            guard scanID == id else { return }
            isScanning = false
            guard let scan else { return }
            groups = scan.groups
            for i in groups.indices { groups[i].apply(keepRule) }
            skippedSummary = scan.skippedSummary
            needsScan = false
            hasScanned = true
        }
    }

    func stopScan() {
        scanTask?.cancel()
        scanID = UUID()
        isScanning = false
    }

    func toggle(group: DuplicateGroup.ID, file: DuplicateFile.ID) {
        groups.firstIndex { $0.id == group }.map { groups[$0].toggle(file) }
    }

    func keep(group: DuplicateGroup.ID, file: DuplicateFile.ID) {
        groups.firstIndex { $0.id == group }.map { groups[$0].keep(file) }
    }

    func setCopiesSelected(_ selected: Bool) {
        for i in groups.indices { groups[i].setCopiesSelected(selected) }
    }

    /// `removals` is what the confirmation showed, not whatever is marked now.
    func remove(_ removals: [DuplicateRemoval], permanently: Bool) {
        guard !removals.isEmpty, !isBusy else { return }
        isRemoving = true
        removalStep = 0
        removalTotal = removals.count
        removalItemName = nil
        removalTask = Task {
            let result = await VerifiedRemover().removeDuplicates(removals, permanently: permanently) { [self] step, total, url in
                self.removalStep = step
                self.removalTotal = total
                self.removalItemName = url.lastPathComponent
            }
            let gone = Set(result.removed)
            forget(result.removed)
            let files = removals.map(\.file).filter { gone.contains($0.url) }
            isRemoving = false
            resultMessage = FileRemovalWording.result(
                result,
                size: files.reduce(0) { $0 + $1.size },
                reclaimable: files.reduce(0) { $0 + $1.reclaimable },
                permanently: permanently
            )
            if !result.skipped.isEmpty { needsScan = true }
        }
    }

    func cancelRemoval() { removalTask?.cancel() }

    /// Drops what left the disk, whichever screen removed it. A removed folder
    /// takes the files inside it along.
    private func forget(_ urls: [URL]) {
        guard !urls.isEmpty, !groups.isEmpty else { return }
        let gone = Set(urls.map(\.path))
        groups = groups.compactMap { group in
            group.filteringPaths(rule: keepRule) { url in
                var path = url.path
                while path.count > 1 {
                    if gone.contains(path) { return false }
                    path = (path as NSString).deletingLastPathComponent
                }
                return true
            }
        }
    }
}

/// What a confirmation dialog is asking about, frozen when it opened.
struct PendingRemoval<Item> {
    let items: [Item]
    let size: Int64
    let hardLinks: Int
    let permanently: Bool

    var title: String { FileRemovalWording.confirmTitle(count: items.count, permanently: permanently) }
    var message: String {
        FileRemovalWording.confirmMessage(count: items.count, size: size, hardLinks: hardLinks, permanently: permanently)
    }
}

/// Spinner with a stop button, shown in place of the list during a search.
struct StoppableScanView: View {
    let text: String
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ScanningOrbView(size: 64)
            Text(text).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            Button(L("Parar"), action: onStop).keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DuplicatesView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var model = DuplicatesViewModel.shared
    @State private var pending: PendingRemoval<DuplicateRemoval>?
    @State private var deletePermanently = false

    var body: some View {
        VStack(spacing: 0) {
            foldersBar
            optionsBar
            Divider()

            if model.isScanning {
                StoppableScanView(text: model.scanProgress, onStop: model.stopScan)
            } else if model.groups.isEmpty {
                EmptyState(
                    systemImage: "doc.on.doc",
                    title: model.hasScanned && !model.needsScan ? L("Nenhum duplicado nessas pastas") : L("Procure arquivos repetidos"),
                    message: model.folders.isEmpty
                        ? L("Adicione uma ou mais pastas para comparar o conteúdo dos arquivos.")
                        : model.needsScan ? L("Clique em Escanear para comparar os arquivos dessas pastas.") : model.skippedSummary
                ) {
                    if model.folders.isEmpty {
                        Button(L("Adicionar pasta…")) { model.addFolder() }.buttonStyle(.glassProminent)
                    } else if model.needsScan {
                        Button(L("Escanear"), action: model.startScan).buttonStyle(.glassProminent)
                    }
                }
            } else {
                // LazyVStack(pinnedViews:) instead of List — see JunkView for
                // why: it's the mechanism that actually guarantees a pinned
                // section header while its content scrolls.
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(model.groups) { group in
                            Section {
                                ForEach(group.files) { file in
                                    fileRow(file, in: group)
                                    Divider().padding(.leading, 20)
                                }
                            } header: {
                                Text(L("\(group.files.count) arquivos iguais · \(ByteFormat.string(group.size)) cada"))
                                    .pinnedHeader()
                            }
                        }
                    }
                }
                .clipped()
            }

            Divider()
            footer
        }
        .removalOverlay(
            isActive: model.isRemoving,
            title: L("Removendo…"),
            itemName: model.removalItemName,
            step: model.removalStep,
            total: model.removalTotal,
            onCancel: model.cancelRemoval
        )
        .channelToolbar(title: L("Duplicados")) {
            if model.isScanning {
                Button(action: model.stopScan) { Label(L("Parar"), systemImage: "stop.fill") }
            } else {
                Button(action: model.startScan) { Label(L("Escanear"), systemImage: "arrow.clockwise") }
                    .disabled(model.folders.isEmpty || model.isRemoving)
            }
        }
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

    private var foldersBar: some View {
        HStack {
            if model.folders.isEmpty {
                Text(L("Nenhuma pasta. Adicione uma para procurar duplicados.")).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    // Plain content chips, not glass: these are data (the
                    // chosen folders), not floating controls above content.
                    HStack(spacing: 6) {
                        ForEach(model.folders, id: \.self) { folder in
                            HStack(spacing: 4) {
                                Text(folder.lastPathComponent)
                                Button { model.removeFolder(folder) } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(L("Tirar \(folder.lastPathComponent)"))
                            }
                            .help(folder.path)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(theme.surfaceCard, in: Capsule())
                        }
                    }
                }
            }
            Spacer()
            Button(L("Adicionar pasta…")) { model.addFolder() }
        }
        .disabled(model.isBusy)
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private var optionsBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                Toggle(L("Incluir pacotes e pastas de projetos"), isOn: $model.includeSkipped)
                    .toggleStyle(.checkbox)
                    .help(L("Procura também dentro de apps, bibliotecas de fotos, node_modules, .git e pastas de build. Apagar arquivos ali pode estragar o app ou o projeto."))
                if !model.groups.isEmpty {
                    HStack(spacing: 12) {
                        Picker(L("Manter"), selection: $model.keepRule) {
                            ForEach(DuplicateKeepRule.allCases) { Text($0.title).tag($0) }
                        }
                        .fixedSize()
                        Spacer()
                        Button(L("Marcar cópias")) { model.setCopiesSelected(true) }
                            .help(L("Marca todos os arquivos, menos o que fica em cada grupo."))
                        Button(L("Desmarcar")) { model.setCopiesSelected(false) }
                            .disabled(model.removals.isEmpty)
                    }
                }
            }
            .disabled(model.isBusy)
            if !model.groups.isEmpty, !model.isScanning, let note = listNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.bottom, 10)
    }

    private var listNote: String? {
        model.needsScan ? L("A lista pode estar desatualizada. Clique em Escanear para atualizar.") : model.skippedSummary
    }

    private func fileRow(_ file: DuplicateFile, in group: DuplicateGroup) -> some View {
        HStack {
            Toggle(isOn: Binding(
                get: { file.selected },
                set: { _ in model.toggle(group: group.id, file: file.id) }
            )) {
                HStack(spacing: 8) {
                    AppIconView(url: file.url, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(file.url.deletingLastPathComponent().path)
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(file.keep)
            .help(file.paths.map(\.path).joined(separator: "\n"))
            Spacer()
            if file.isHardLinked {
                Text(L("hard link")).font(.caption).foregroundStyle(.secondary)
                    .help(L("Este arquivo tem mais de um nome no disco. Apagar este não libera espaço."))
            }
            Text(file.stamp.modified, format: .dateTime.day().month().year())
                .font(.caption).foregroundStyle(.secondary)
                .help(L("Data de modificação"))
            if file.keep {
                StatusPill(text: L("fica"), tint: .green).frame(width: 90)
            } else {
                Button(L("Manter este")) { model.keep(group: group.id, file: file.id) }
                    .controlSize(.small)
                    .frame(width: 90)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 7)
    }

    private var footer: some View {
        let removals = model.removals
        let size = removals.reduce(0) { $0 + $1.file.size }
        return HStack {
            Text(L("Selecionado: \(FileRemovalWording.files(removals.count)), \(ByteFormat.string(size))")).foregroundStyle(.secondary)
            Spacer()
            Toggle(L("Apagar para sempre"), isOn: $deletePermanently).toggleStyle(.checkbox)
            Button(deletePermanently ? L("Apagar para sempre…") : L("Mover para a Lixeira…")) {
                pending = PendingRemoval(
                    items: removals, size: size,
                    hardLinks: removals.filter(\.file.isHardLinked).count,
                    permanently: deletePermanently
                )
            }
            .buttonStyle(.glassProminent)
            .disabled(removals.isEmpty || model.isBusy)
        }
        .actionBar()
    }
}
