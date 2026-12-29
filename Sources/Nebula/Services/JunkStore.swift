import SwiftUI

/// The one scan of "Lixo do Sistema" that Início and the review screen share,
/// so what Início found is what the user reviews, without scanning twice.
@MainActor
final class JunkStore: ObservableObject {
    static let shared = JunkStore()

    @Published private(set) var categories: [JunkCategoryResult] = []
    /// nil until a scan reaches its end.
    @Published private(set) var scannedAt: Date?

    @Published private(set) var isScanning = false
    @Published private(set) var scanningCategory: String?
    @Published private(set) var scanStep = 0
    @Published private(set) var scanTotal = JunkCategoryKind.allCases.count

    @Published private(set) var isCleaning = false
    @Published private(set) var cleaningItemName: String?
    @Published private(set) var cleaningStep = 0
    @Published private(set) var cleaningTotal = 1
    @Published var resultAlert: CleanupResult?

    @Published private(set) var projectFolders: [URL]
    @Published private(set) var neverRemove: Set<String>

    struct CleanupResult: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    let preferences: JunkPreferences
    private let scanner: JunkScanner
    private let runningApps: @MainActor () -> Set<String>
    private let remover = FileRemover()
    private var choices: [String: JunkChoice] = [:]
    private var scanTask: Task<Void, Never>?
    private var cleanTask: Task<Void, Never>?

    init(
        scanner: JunkScanner = JunkScanner(),
        preferences: JunkPreferences = JunkPreferences(),
        runningApps: @escaping @MainActor () -> Set<String> = { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }
    ) {
        self.scanner = scanner
        self.preferences = preferences
        self.runningApps = runningApps
        projectFolders = preferences.projectFolders
        neverRemove = preferences.neverRemove
        // No queue: it is always posted on the main actor, and `.main` would
        // wait forever under `--check`, where that isn't the main thread.
        NotificationCenter.default.addObserver(forName: .nebulaFilesRemoved, object: nil, queue: nil) { [weak self] note in
            let urls = note.object as? [URL] ?? []
            MainActor.assumeIsolated { self?.forget(urls) }
        }
    }

    var totals: (selected: Int64, others: Int64) { JunkRules.totals(categories) }
    var hasVisibleItems: Bool { categories.contains { !$0.visibleItems.isEmpty } }

    // MARK: Scan

    func startScan() {
        guard !isCleaning else { return }
        scanTask?.cancel()
        isScanning = true
        scanStep = 0
        scanningCategory = nil
        scanTask = Task { await runScan() }
    }

    func cancelScan() {
        scanTask?.cancel()
        isScanning = false
    }

    private func runScan() async {
        let found = try? await scanner.scan(projectRoots: projectFolders) { [weak self] kind, step, total in
            // A newer scan may already own the progress on screen.
            guard let self, !Task.isCancelled else { return }
            self.scanningCategory = kind.title
            self.scanStep = step
            self.scanTotal = total
        }
        guard !Task.isCancelled else { return }
        isScanning = false
        guard let found else { return }
        categories = found
        scannedAt = Date()
        refresh()
    }

    /// For the review screen: keeps a recent result, only checking which apps
    /// are open now; scans when there is none or it is too old to trust.
    func prepareForReview() {
        guard !isScanning, !isCleaning else { return }
        if let scannedAt, Date().timeIntervalSince(scannedAt) < 30 * 60 { refresh() } else { startScan() }
    }

    private func refresh() {
        let context = JunkScanContext(neverRemove: neverRemove, choices: choices, runningBundleIDs: runningApps())
        categories = JunkRules.apply(context, to: categories)
    }

    /// Another screen (Lupa, Duplicados…) may have removed something listed here.
    private func forget(_ urls: [URL]) {
        let removed = Set(urls.map(JunkRules.key))
        for i in categories.indices {
            categories[i].items.removeAll { item in
                removed.contains(item.key) || removed.contains { JunkRules.isInside(item.key, $0) }
            }
        }
    }

    // MARK: Choices

    func toggle(_ item: JunkItem) {
        choices[item.key] = JunkChoice(selected: !item.selected, appWasOpen: item.appIsOpen)
        refresh()
    }

    func setNeverRemove(_ key: String, _ protected: Bool) {
        if protected { neverRemove.insert(key) } else { neverRemove.remove(key) }
        preferences.neverRemove = neverRemove
        refresh()
    }

    /// Returns why a folder was refused, if any was.
    @discardableResult
    func addProjectFolders(_ urls: [URL]) -> String? {
        var refusal: String?
        for url in urls {
            if let reason = JunkRules.refusal(forProjectFolder: url, home: preferences.home) { refusal = reason; continue }
            guard !projectFolders.contains(where: { JunkRules.key(for: $0) == JunkRules.key(for: url) }) else { continue }
            projectFolders.append(url)
        }
        preferences.projectFolders = projectFolders
        return refusal
    }

    func removeProjectFolder(_ url: URL) {
        projectFolders.removeAll { $0 == url }
        preferences.projectFolders = projectFolders
    }

    // MARK: Cleanup

    func clean(permanently: Bool) {
        let items = JunkRules.itemsToRemove(categories)
        guard !items.isEmpty, !isCleaning, !isScanning else { return }
        isCleaning = true
        cleaningStep = 0
        cleaningTotal = items.count
        cleaningItemName = nil
        cleanTask = Task { await runClean(items, permanently: permanently) }
    }

    func cancelClean() { cleanTask?.cancel() }

    private func runClean(_ items: [JunkItem], permanently: Bool) async {
        let urls = items.map(\.url)
        let onProgress: @MainActor (Int, Int, URL) -> Void = { [weak self] step, total, url in
            guard let self else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                self.cleaningStep = step
                self.cleaningTotal = total
                self.cleaningItemName = url.lastPathComponent
            }
        }
        let result = permanently
            ? await remover.deletePermanently(urls, onProgress: onProgress)
            : await remover.moveToTrash(urls, onProgress: onProgress)

        let gone = Set(result.succeeded)
        let removed = items.filter { gone.contains($0.url) }
        // What is gone starts over with the default if it ever comes back.
        removed.forEach { choices[$0.key] = nil }

        let text = JunkRules.summary(of: result, bytes: removed.reduce(0) { $0 + $1.size }, permanently: permanently)
        resultAlert = CleanupResult(title: text.title, message: text.message)
        isCleaning = false
        // Always rescan, success or not, so the list reflects reality.
        startScan()
    }

    /// For the checks: waits for whatever is running to end.
    func settle() async {
        await cleanTask?.value
        await scanTask?.value
    }
}
