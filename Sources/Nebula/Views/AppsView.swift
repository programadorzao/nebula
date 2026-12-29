import SwiftUI
import AppKit

@MainActor
final class AppsViewModel: ObservableObject {
    @Published var apps: [InstalledApp] = []
    @Published var selectedApp: InstalledApp?
    @Published var leftovers: [AppLeftover] = []
    @Published var isLoadingApps = false
    @Published var isLoadingLeftovers = false
    @Published var isUninstalling = false
    @Published var isClosingApp = false
    /// Stays on screen, over whichever pane is showing, until closed.
    @Published var problem: Problem?
    @Published var unreadableFolders: [String] = []
    @Published var removalItemName: String?
    @Published var removalStep = 0
    @Published var removalTotal = 1

    struct Problem {
        let message: String
        /// The app to show in Finder, when moving it by hand is the way out.
        var appURL: URL?
    }

    private let scanner = AppsScanner()
    private let remover = FileRemover()
    private var scanTask: Task<([AppLeftover], unreadable: [String]), Never>?
    private var removalTask: Task<Void, Never>?

    var isBusy: Bool { isUninstalling || isClosingApp }
    var canRemove: Bool { selectedApp != nil && selectedApp?.protection == nil && !isLoadingLeftovers && !isBusy }
    /// The app was moved by hand, or before a Cancelar: only leftovers remain.
    var selectedAppIsGone: Bool { selectedApp.map { !FS.exists($0.url) } ?? false }
    var selectedLeftovers: [AppLeftover] { leftovers.filter(\.selected) }

    func loadApps() async {
        // Coming back while a removal is running keeps the list as it is.
        guard !isBusy else { return }
        isLoadingApps = apps.isEmpty
        defer { isLoadingApps = false }
        await refreshAppsQuietly()
    }

    /// Rescan without the full-screen "Procurando apps instalados…"
    /// takeover — used right after an uninstall, where the list is already
    /// on screen and just needs to drop the app that's gone.
    private func refreshAppsQuietly() async {
        let found = await scanner.scanApplications()
        // Leaving the screen stops the scan halfway, with wrong sizes.
        if !Task.isCancelled { apps = found }
    }

    func select(_ app: InstalledApp) async {
        guard !isBusy else { return }
        scanTask?.cancel()
        selectedApp = app
        leftovers = []
        problem = nil
        isLoadingLeftovers = app.protection == nil
        guard isLoadingLeftovers else { return }

        let scanner = self.scanner
        let task = Task.detached { (await scanner.scanLeftovers(for: app), unreadable: scanner.unreadableFolders()) }
        scanTask = task
        let (found, unreadable) = await task.value
        // Another app was chosen meanwhile: this result isn't for it.
        guard !task.isCancelled, scanTask == task, selectedApp?.id == app.id else { return }
        leftovers = found
        unreadableFolders = unreadable
        isLoadingLeftovers = false
    }

    func toggle(_ id: AppLeftover.ID) {
        guard let i = leftovers.firstIndex(where: { $0.id == id }) else { return }
        leftovers[i].selected.toggle()
    }

    // MARK: - Closing the app first

    /// The app itself and any helper running from inside it.
    private func runningParts(of app: InstalledApp) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { running in
            guard !running.isTerminated, let url = running.bundleURL else { return false }
            return AppsScanner.isInside(url.path, app.url)
        }
    }

    func isRunning(_ app: InstalledApp) -> Bool { !runningParts(of: app).isEmpty }

    /// Asks the app to quit, the same as ⌘Q, so it can still offer to save.
    func closeSelectedApp() async -> Bool {
        guard let app = selectedApp, !isBusy else { return false }
        isClosingApp = true
        defer { isClosingApp = false }
        problem = nil
        runningParts(of: app).forEach { $0.terminate() }
        for _ in 0..<40 {
            if !isRunning(app) { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        problem = Problem(message: L("\(app.name) continua aberto. Veja se ele está perguntando algo, feche e tente de novo."))
        return false
    }

    // MARK: - Removal

    func uninstall() {
        guard canRemove, let app = selectedApp else { return }
        isUninstalling = true
        problem = nil
        removalStep = 0
        removalItemName = nil
        removalTask = Task {
            await remove(app)
            isUninstalling = false
            removalTask = nil
        }
    }

    func cancelRemoval() { removalTask?.cancel() }

    private func remove(_ app: InstalledApp) async {
        if isRunning(app) {
            problem = Problem(message: L("\(app.name) foi aberto de novo. Feche antes de remover."))
            return
        }
        // Already dragged to the Trash by hand: only the leftovers remain,
        // unless it was just moved to another folder and still uses them.
        let isGone = selectedAppIsGone
        if isGone, let id = app.bundleIdentifier, await scanner.isStillInstalled(id) {
            problem = Problem(message: L("\(app.name) mudou de lugar e continua instalado. Nada foi removido."))
            return
        }

        let chosen = selectedLeftovers.map(\.url)
        let agents = FS.library("LaunchAgents").path
        let labels = Dictionary(uniqueKeysWithValues: chosen
            .filter { $0.deletingLastPathComponent().path == agents }
            .compactMap { url in LaunchAgentControl.PlistInfo(at: url).label.map { (url, $0) } })

        removalTotal = chosen.count + (isGone ? 0 : 1)
        let remover = self.remover
        let outcome = await Uninstaller.run(
            app: isGone ? nil : app.url,
            leftovers: chosen,
            trash: { await remover.moveToTrash($0, onProgress: $1) },
            onProgress: { [weak self] step, total, url in
                self?.removalStep = step
                self?.removalTotal = total
                self?.removalItemName = url.lastPathComponent
            }
        )

        await scanner.unloadAgents(labels: outcome.leftovers.succeeded.compactMap { labels[$0] })
        if let message = Uninstaller.message(for: outcome, appName: app.name, asked: chosen.count) {
            problem = Problem(message: message, appURL: outcome.appError == nil ? nil : app.url)
        }

        let moved = Set(outcome.leftovers.succeeded)
        leftovers.removeAll { moved.contains($0.url) }
        // The app is still there: keep its details open, nothing changed.
        guard outcome.appMoved || isGone else { return }
        // Something was left behind: keep it on screen to try again.
        if leftovers.contains(where: \.selected) == false {
            selectedApp = nil
            leftovers = []
        }
        // Its own task: Cancelar must not leave the removed app in the list.
        await Task { await refreshAppsQuietly() }.value
    }
}

/// The app's real icon from Finder — this alone makes the uninstaller read
/// as a serious utility instead of a generic file browser: every row is
/// instantly recognizable the way it would be in Finder or Launchpad.
struct AppIconView: View {
    let url: URL
    var size: CGFloat = 32

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .frame(width: size, height: size)
    }
}

struct AppsView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @StateObject private var model = AppsViewModel()
    @State private var showConfirm = false
    @State private var showCloseApp = false

    var body: some View {
        // A plain HStack, not a nested NavigationSplitView: the nested split
        // view's own column divider was bleeding its chrome up into the
        // window's real (outer) toolbar, showing as a stray vertical line
        // cutting across the blank part of the title bar. A fixed-width
        // master column + Divider gives the identical master/detail layout
        // without a second split view fighting the outer one for toolbar space.
        Group {
            // While scanning, one full-width state — not a left/right split
            // with "Escolha um app" already sitting on the right half as if
            // there were something to choose from yet.
            if model.isLoadingApps {
                VStack(spacing: 14) {
                    ScanningOrbView(size: 64)
                    Text(L("Procurando apps instalados…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    appsList
                        .frame(width: 280)
                    Divider()
                    VStack(spacing: 0) {
                        if let problem = model.problem { problemBanner(problem) }
                        if let app = model.selectedApp {
                            detail(for: app)
                        } else {
                            emptyDetail
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .channelToolbar(title: L("Desinstalador"))
        .task { await model.loadApps() }
    }

    // MARK: - Apps list (master column)

    @ViewBuilder
    private var appsList: some View {
        if model.apps.isEmpty {
            ContentUnavailableView(L("Nenhum app encontrado"), systemImage: "questionmark.app")
        } else {
            // No native `selection:` binding — same reasoning as the main
            // sidebar (ContentView.sidebarRow): macOS always draws a List's
            // selection highlight in the *system* accent, never the app's
            // own `.tint()`. Each row is its own Button instead, colored
            // with the actually-chosen accent via `.listRowBackground`.
            List(model.apps) { app in
                let isSelected = model.selectedApp?.id == app.id
                Button {
                    Task { await model.select(app) }
                } label: {
                    HStack(spacing: 10) {
                        AppIconView(url: app.url, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name).font(.callout)
                            Text(app.aliasTarget != nil ? L("Atalho") : app.bundleIdentifier ?? L("Identificador desconhecido"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if app.aliasTarget == nil {
                            Text(ByteFormat.string(app.size))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? theme.accentColor.opacity(0.38) : .clear)
                )
            }
            // Without this, the List's default background shows through as a
            // flat black block in dark mode — clashing with the toolbar's
            // violet material right above it (the "header ta zoando" look).
            // Same fix already used by DisksView/TrashView/LargeFilesView.
            .scrollContentBackground(.hidden)
            .clipped()
            .disabled(model.isBusy)
        }
    }

    // MARK: - Problem banner

    /// Inline and not an alert: it has to be seen both when the details stay
    /// open (the app couldn't be moved) and when they close.
    private func problemBanner(_ problem: AppsViewModel.Problem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 8) {
                Text(problem.message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if let url = problem.appURL {
                    Button(L("Mostrar no Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
            Spacer(minLength: 0)
            Button { model.problem = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Fechar aviso"))
        }
        .nebulaCard(padding: 12)
        .padding(12)
    }

    // MARK: - Empty detail state

    private var emptyDetail: some View {
        EmptyState(systemImage: "square.grid.2x2", title: L("Escolha um app"),
                   message: L("Veja tudo que o app espalhou pelo Mac antes de remover."))
    }

    // MARK: - Detail (selected app)

    private func detail(for app: InstalledApp) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                AppIconView(url: app.url, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title2.bold())
                    Text(app.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(role: .destructive) {
                    if model.isRunning(app) { showCloseApp = true } else { showConfirm = true }
                } label: {
                    if model.isUninstalling || model.isClosingApp {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(model.isClosingApp ? L("Fechando…") : L("Removendo…"))
                        }
                    } else {
                        Text(L("Remover"))
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .disabled(!model.canRemove)
            }
            .padding(20)
            Divider()

            if let protection = app.protection {
                VStack(spacing: 10) {
                    Image(systemName: app.aliasTarget == nil ? "lock.fill" : "arrowshape.turn.up.right.fill")
                        .font(.system(size: 36)).foregroundStyle(.secondary)
                    Text(L("Não dá para remover por aqui")).font(.headline)
                    Text(protection.explanation)
                        .font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.isLoadingLeftovers {
                VStack(spacing: 14) {
                    ScanningOrbView(size: 56)
                    Text(L("Procurando sobras pelo Mac…")).font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if model.leftovers.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 36)).foregroundStyle(.green)
                        Text(L("Nenhuma sobra encontrada")).font(.headline)
                        Text(L("Esse app não deixou caches, preferências ou logs identificáveis."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    leftoversList
                }
                if !model.unreadableFolders.isEmpty {
                    HStack {
                        Text(L("Sem permissão para olhar em: \(model.unreadableFolders.joined(separator: ", ")). \(SystemSettings.fullDiskAccessSteps)"))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Abrir Ajustes")) { SystemSettings.openFullDiskAccess() }
                    }
                    .padding(12)
                }
            }
        }
        .removalOverlay(
            isActive: model.isUninstalling,
            title: L("Removendo \(app.name)…"),
            itemName: model.removalItemName,
            step: model.removalStep,
            total: model.removalTotal,
            onCancel: { model.cancelRemoval() }
        )
        .confirmationDialog(L("\(app.name) está aberto. Fechar para remover?"), isPresented: $showCloseApp, titleVisibility: .visible) {
            Button(L("Fechar o app")) {
                Task { if await model.closeSelectedApp() { showConfirm = true } }
            }
            Button(L("Cancelar"), role: .cancel) {}
        } message: {
            Text(L("Se houver algo sem salvar, o app pergunta antes de fechar."))
        }
        .confirmationDialog(model.selectedAppIsGone ? L("\(app.name) já não está aqui. Mover as sobras para a Lixeira?") : L("Mover \(app.name) para a Lixeira?"), isPresented: $showConfirm, titleVisibility: .visible) {
            Button(L("Mover para a Lixeira"), role: .destructive) { model.uninstall() }
            Button(L("Cancelar"), role: .cancel) {}
        } message: {
            Text(confirmationDetail)
        }
    }

    private var confirmationDetail: String {
        let chosen = model.selectedLeftovers
        guard !chosen.isEmpty else { return model.selectedAppIsGone ? L("Nenhuma sobra está marcada.") : L("Nenhuma sobra está marcada, só o app vai.") }
        let size = ByteFormat.string(chosen.reduce(0) { $0 + $1.size })
        if model.selectedAppIsGone { return "\(chosen.count == 1 ? L("1 sobra marcada") : L("\(chosen.count) sobras marcadas")) (\(size))." }
        return "\(chosen.count == 1 ? L("Vai junto 1 sobra marcada") : L("Vão junto \(chosen.count) sobras marcadas")) (\(size))."
    }

    private var leftoversList: some View {
        let certain = model.leftovers.filter(\.certain), maybe = model.leftovers.filter { !$0.certain }
        return List {
            if !certain.isEmpty {
                Section(L("Deste app")) { ForEach(certain) { leftoverRow($0) } }
            }
            if !maybe.isEmpty {
                Section {
                    ForEach(maybe) { leftoverRow($0) }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Talvez seja deste app"))
                        Text(L("Bate só pelo nome, então pode ser de outro. Confira antes de marcar.")).font(.caption2)
                    }
                }
            }
        }
    }

    private func leftoverRow(_ leftover: AppLeftover) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { leftover.selected }, set: { _ in model.toggle(leftover.id) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(leftover.url.lastPathComponent)
                    Text(leftover.url.deletingLastPathComponent().path)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .toggleStyle(.checkbox)
            Spacer()
            Text(ByteFormat.string(leftover.size)).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
