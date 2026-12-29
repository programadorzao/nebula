import SwiftUI
import AppKit

/// Where the user is in the Lupa. What was measured lives in `LensStore`,
/// which survives leaving the screen.
@MainActor
final class LensViewModel: ObservableObject {
    @Published private(set) var path: [URL] { didSet { store.lastPath = path } }
    @Published private(set) var hasFullDiskAccess = LensScanner.hasFullDiskAccess
    @Published var trashError: String?
    /// On their way to the Trash.
    @Published private(set) var moving: Set<LensNode.ID> = []
    @Published private(set) var movedSomething = false

    private let store = LensStore.shared
    private let remover = FileRemover()

    init() { path = LensStore.shared.lastPath }

    var current: URL { path.last ?? LensScanner.root }
    var isAtRoot: Bool { current.path == "/" }
    private var level: LensStore.Level? { store.levels[current.path] }
    var isLoading: Bool { level == nil }
    var nodes: [LensNode] { level?.nodes ?? [] }
    var pending: Int { level?.pending ?? 0 }
    /// Bubbles only for folders whose size is already known.
    var directories: [LensNode] { nodes.filter { $0.isDirectory && $0.size > 0 } }

    func appear() {
        hasFullDiskAccess = LensScanner.hasFullDiskAccess
        // The folder may be gone since the last visit.
        while path.count > 1 && !FS.exists(current) { path.removeLast() }
        store.measure(current)
        store.refreshTrashSize()
    }

    /// Forgets everything measured and starts over (files changed, permission granted…).
    func refresh() {
        hasFullDiskAccess = LensScanner.hasFullDiskAccess
        store.restart(current)
    }

    /// Recoverable. `LensStore` hears about it like any other removal and
    /// fixes the sizes shown.
    func moveToTrash(_ node: LensNode) {
        guard node.canTrash, moving.insert(node.id).inserted else { return }
        Task {
            let result = await remover.moveToTrash([node.url])
            moving.remove(node.id)
            if let failure = result.failures.first {
                trashError = L("\"\(node.name)\" não foi para a Lixeira: \(RemovalReason.text(failure.error, url: failure.url))")
            } else {
                movedSomething = true
            }
        }
    }

    func revealInFinder(_ node: LensNode) {
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    func enter(_ node: LensNode) {
        guard node.isDirectory else { return }
        go(to: path + [node.url])
    }

    func goBack() {
        guard path.count > 1 else { return }
        go(to: path.dropLast())
    }

    func goToDisk() { go(to: [LensScanner.root]) }
    func goHome() { go(to: [FS.home]) }

    func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { go(to: [url]) }
    }

    private func go(to newPath: [URL]) {
        path = newPath
        store.measure(current)
    }
}

struct LensView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @StateObject private var model = LensViewModel()
    @ObservedObject private var store = LensStore.shared
    @State private var mode: Mode = .discover
    @State private var pendingTrash: LensNode?
    /// Goes to the Lixeira channel; without it that button isn't shown.
    var openTrash: (() -> Void)?

    private enum Mode: CaseIterable {
        case discover, list
        var title: String { self == .discover ? L("Descobrir") : L("Lista") }
    }

    private var maxSize: Int64 { model.nodes.map(\.size).max() ?? 1 }

    private var subtitle: String {
        let place = model.isAtRoot ? L("Macintosh HD (Mac inteiro)") : model.current.path
        return model.pending > 0 ? L("\(place) · medindo \(model.pending) \(model.pending == 1 ? L("item") : L("itens"))…") : place
    }

    /// Without Full Disk Access macOS hides parts of the disk (other users,
    /// Mail, Safari, some Library folders) — those end up in "Sistema…".
    @ViewBuilder private var fullDiskAccessBanner: some View {
        if !model.hasFullDiskAccess {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill")
                Text(L("Algumas pastas são protegidas pelo macOS e entram em \"Sistema, snapshots e itens protegidos\". Para medir tudo, dê Acesso Total ao Disco ao Nebula. \(SystemSettings.fullDiskAccessSteps)"))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("Abrir Ajustes")) { SystemSettings.openFullDiskAccess() }
                    .buttonStyle(.glass)
            }
            .foregroundStyle(.white)
            .padding(12)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    /// Moving to the Trash frees nothing by itself; without this it looks
    /// like the Lupa took space back that the disk still has in use.
    @ViewBuilder private var trashBanner: some View {
        if model.movedSomething || (model.isAtRoot && store.trashSize > 0) {
            HStack(spacing: 10) {
                Image(systemName: "trash.fill")
                // Unknown without Full Disk Access, or if it went to another disk's Trash.
                Text(store.trashSize > 0 ? L("Na Lixeira: \(ByteFormat.string(store.trashSize))") : L("Foi para a Lixeira")).font(.callout.weight(.semibold))
                Text(L("Esse espaço só volta quando você esvaziar.")).font(.caption)
                Spacer()
                if let openTrash {
                    Button(L("Ir para a Lixeira"), action: openTrash).buttonStyle(.glass)
                }
            }
            .foregroundStyle(mode == .discover ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(12)
            .background((mode == .discover ? Color.white : theme.accentColor).opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.isLoading {
                VStack(spacing: 10) {
                    ScanningOrbView(size: 72)
                    Text(model.isAtRoot ? L("Medindo o disco inteiro…") : L("Medindo…"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.nodes.isEmpty {
                EmptyState(systemImage: "folder", title: L("Pasta vazia"))
            } else if mode == .discover {
                discoverContent
            } else {
                listContent
            }
        }
        .channelToolbar(title: L("Lupa de Espaço"), subtitle: subtitle) {
            // Icon-only buttons, not text pills: four separate text buttons
            // each getting their own glass "pill" in the toolbar read as
            // cluttered — this is the normal macOS toolbar density (icon +
            // tooltip), same as Finder's own back/forward and path controls.
            Button(action: model.goBack) { Image(systemName: "chevron.left") }
                .help(L("Voltar"))
                .disabled(model.path.count <= 1)
            Button(action: model.goToDisk) { Image(systemName: "internaldrive") }
                .help(L("Mac inteiro"))
            Button(action: model.goHome) { Image(systemName: "house") }
                .help(L("Pasta pessoal"))
            Button(action: model.chooseRoot) { Image(systemName: "folder.badge.plus") }
                .help(L("Escolher pasta…"))
            Button(action: model.refresh) { Image(systemName: "arrow.clockwise") }
                .help(L("Medir de novo"))

            Picker("", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .id(Language.current) // keeps the old width otherwise
        }
        .toolbarColorScheme(mode == .discover ? .dark : nil, for: .windowToolbar)
        .confirmationDialog(
            pendingTrash.map { L("Mover \"\($0.name)\" para a Lixeira?") } ?? "",
            isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }),
            titleVisibility: .visible,
            presenting: pendingTrash
        ) { node in
            Button(L("Mover para a Lixeira (\(node.isMeasured ? ByteFormat.string(node.size) : L("tamanho ainda medindo")))"), role: .destructive) {
                model.moveToTrash(node)
            }
            Button(L("Cancelar"), role: .cancel) {}
        } message: { node in
            Text(L("\(node.url.path)\n\nDá para recuperar até você esvaziar a Lixeira, e o espaço só volta depois disso."))
        }
        .alert(L("Não foi possível mover"), isPresented: Binding(get: { model.trashError != nil }, set: { if !$0 { model.trashError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.trashError ?? "")
        }
        .task {
            DiskWidgetRefresh.start()
            model.appear()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Came back from granting Full Disk Access in Ajustes: measure again.
            if !model.hasFullDiskAccess && LensScanner.hasFullDiskAccess { model.refresh() }
        }
    }

    // MARK: - Discover (bubble "galaxy") — fully immersive violet, edge to edge

    private var discoverContent: some View {
        ZStack {
            theme.heroGradient.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(spacing: 4) {
                        Text(L("Descubra seu armazenamento")).font(.title.bold())
                        Text(L("As pastas que mais pesam aqui dentro, de relance."))
                            .font(.callout).opacity(0.85)
                    }
                    .frame(maxWidth: .infinity)

                    if model.directories.isEmpty {
                        Text(L("Só arquivos nesta pasta — mude para a lista para ver tudo."))
                            .font(.callout).opacity(0.85)
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        BubbleClusterView(nodes: model.directories, open: model.enter)
                            .frame(height: 340)
                    }

                    trashBanner
                    fullDiskAccessBanner

                    VStack(alignment: .leading, spacing: 0) {
                        Text(L("Todos os itens")).font(.headline).padding(16)
                        VStack(spacing: 0) {
                            ForEach(model.nodes) { node in
                                darkRow(for: node)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                if node.id != model.nodes.last?.id {
                                    Divider().overlay(.white.opacity(0.15)).padding(.leading, 16)
                                }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
                }
                .foregroundStyle(.white)
                .padding(24)
            }
        }
    }

    private func darkRow(for node: LensNode) -> some View {
        HStack(spacing: 10) {
            Button { model.enter(node) } label: {
                HStack {
                    Image(systemName: node.isRest ? "lock.fill" : node.isDirectory ? "folder.fill" : "doc")
                        .foregroundStyle(.white.opacity(0.85))
                    Text(node.name)
                    Spacer()
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.white.opacity(0.35))
                            .frame(width: geo.size.width * CGFloat(Double(max(0, node.size)) / Double(max(maxSize, 1))))
                    }
                    .frame(width: 120, height: 8)
                    Text(node.isMeasured ? ByteFormat.string(node.size) : L("medindo…"))
                        .frame(width: 90, alignment: .trailing)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .buttonStyle(.plain)
            trashButton(for: node, tint: .white.opacity(0.75))
        }
        .contextMenu { menu(for: node) }
    }

    // MARK: - List

    private var listContent: some View {
        VStack(spacing: 0) {
            trashBanner.padding([.horizontal, .top], 16)
            List(model.nodes) { node in
                row(for: node)
            }
            .scrollContentBackground(.hidden)
            .clipped()
        }
    }

    private func row(for node: LensNode) -> some View {
        HStack(spacing: 10) {
            Button { model.enter(node) } label: {
                HStack {
                    Image(systemName: node.isRest ? "lock.fill" : node.isDirectory ? "folder.fill" : "doc")
                        .foregroundStyle(node.isDirectory ? theme.accentText : .secondary)
                    Text(node.name)
                    Spacer()
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(theme.accentColor.opacity(0.55))
                            .frame(width: geo.size.width * CGFloat(Double(max(0, node.size)) / Double(max(maxSize, 1))))
                    }
                    .frame(width: 120, height: 10)
                    Text(node.isMeasured ? ByteFormat.string(node.size) : L("medindo…")).frame(width: 90, alignment: .trailing).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            trashButton(for: node, tint: Color.secondary)
        }
        .contextMenu { menu(for: node) }
    }

    // MARK: - Removing

    @ViewBuilder
    private func trashButton(for node: LensNode, tint: Color) -> some View {
        // The hidden icon keeps the size column aligned on every row.
        Image(systemName: "trash").hidden().overlay {
            if model.moving.contains(node.id) {
                ProgressView().controlSize(.small)
            } else if node.canTrash {
                Button { pendingTrash = node } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(tint)
                .help(L("Mover para a Lixeira"))
                .accessibilityLabel(L("Mover \(node.name) para a Lixeira"))
            } else if let reason = node.protection {
                Image(systemName: "lock")
                    .foregroundStyle(tint.opacity(0.5))
                    .help(L("Não dá para remover aqui. \(reason)."))
                    .accessibilityLabel(L("Protegido. \(reason)"))
            }
        }
    }

    @ViewBuilder
    private func menu(for node: LensNode) -> some View {
        if !node.isRest {
            if node.isDirectory {
                Button(L("Abrir")) { model.enter(node) }
            }
            Button(L("Mostrar no Finder")) { model.revealInFinder(node) }
            if node.canTrash {
                Divider()
                Button(L("Mover para a Lixeira…"), role: .destructive) { pendingTrash = node }
            }
        }
    }
}
