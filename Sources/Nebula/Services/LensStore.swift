import Foundation
import Combine

/// Every folder level the Lupa measured, finished or still filling in. It
/// outlives the screen, so leaving and coming back (or going up a folder)
/// shows the results instead of starting over.
@MainActor
final class LensStore: ObservableObject {
    static let shared = LensStore(trashFolder: FS.home.appendingPathComponent(".Trash"))

    struct Level {
        var nodes: [LensNode]
        /// Folders still being measured.
        var pending: Int { nodes.reduce(0) { $0 + ($1.isMeasured ? 0 : 1) } }
    }

    @Published private(set) var levels: [String: Level] = [:]
    /// What's sitting in the startup disk's Trash, still taking up space.
    @Published private(set) var trashSize: Int64 = 0
    /// Where the user was, to come back to.
    var lastPath: [URL] = [LensScanner.root]

    /// Goes up on every "Medir de novo"; results of an older one are dropped.
    private(set) var generation = 0
    private(set) var cache = SizeCache()

    private let trashFolder: URL
    private var running: [String: Task<Void, Never>] = [:]
    private var corrections: Task<Void, Never>?
    /// Measured but not on screen yet: sizes arrive one by one and re-sorting
    /// thousands of rows for each would stall the window.
    private var arrived: [String: [String: Int64]] = [:]
    private var removals: AnyCancellable?

    init(trashFolder: URL) {
        self.trashFolder = trashFolder
        // Posted on the main thread, by whichever screen removed files.
        removals = NotificationCenter.default.publisher(for: .nebulaFilesRemoved).sink { [weak self] note in
            guard let urls = note.object as? [URL] else { return }
            MainActor.assumeIsolated { self?.filesRemoved(urls) }
        }
    }

    // MARK: - Measuring

    /// Starts measuring a folder unless that was already done or is under way.
    func measure(_ folder: URL) {
        let key = folder.path
        guard levels[key] == nil, running[key] == nil else { return }
        let generation = generation, cache = cache
        running[key] = Task {
            defer { if self.generation == generation && !Task.isCancelled { running[key] = nil } }
            // Everything in the folder shows up right away; sizes fill in.
            let mark = cache.mark
            let listed = await Task.detached { LensScanner.list(folder, cache: cache) }.value
            guard !Task.isCancelled, show(listed, at: key, since: mark, generation: generation) else { return }

            // A few at a time: the walks block on disk I/O, and a folder with
            // thousands of entries shouldn't tie up every thread at once.
            await withTaskGroup(of: (String, Int64?).self) { group in
                var queue = listed.filter { !$0.isMeasured }.map(\.url)[...]
                func addNext() {
                    guard let url = queue.popFirst() else { return }
                    group.addTask { (url.path, LensScanner.size(of: url, cache: cache)) }
                }
                for _ in 0..<6 { addNext() }
                for await (path, size) in group {
                    guard !Task.isCancelled, self.generation == generation else { group.cancelAll(); break }
                    if let size { queueSize(size, of: path, at: key) }
                    addNext()
                }
            }
            guard !Task.isCancelled, self.generation == generation else { return }
            flush(key, generation: generation)
            if key == "/" { await updateUnaccounted() }
        }
    }

    /// Forgets everything measured and starts over (files changed, permission
    /// granted…), including whatever is being measured right now.
    func restart(_ folder: URL) {
        generation += 1
        running.values.forEach { $0.cancel() }
        running.removeAll()
        arrived.removeAll()
        cache = SizeCache()
        levels.removeAll()
        measure(folder)
        refreshTrashSize()
    }

    /// False when the listing belongs to an old generation and was dropped.
    @discardableResult
    func show(_ nodes: [LensNode], at key: String, since mark: Int, generation: Int) -> Bool {
        guard generation == self.generation else { return false }
        // Removed after the folder was read, before getting here.
        let changed = Set(cache.changes(since: mark, inside: key))
        let current = changed.isEmpty ? nodes : nodes.filter { !changed.contains($0.url.path) || FS.exists($0.url) }
        levels[key] = Level(nodes: Self.sorted(current))
        return true
    }

    /// False when the sizes belong to an old generation and were dropped.
    @discardableResult
    func apply(_ sizes: [String: Int64], at key: String, generation: Int) -> Bool {
        guard generation == self.generation, var level = levels[key] else { return false }
        for i in level.nodes.indices where level.nodes[i].title == nil {
            let path = level.nodes[i].url.path
            // The cache is more current: a removal may have come in between.
            if let size = sizes[path] { level.nodes[i].size = cache.size(of: path) ?? size }
        }
        level.nodes = Self.sorted(level.nodes)
        levels[key] = level
        return true
    }

    private func queueSize(_ size: Int64, of path: String, at key: String) {
        let isFirst = arrived[key] == nil
        arrived[key, default: [:]][path] = size
        guard isFirst else { return }
        let generation = generation
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            flush(key, generation: generation)
        }
    }

    private func flush(_ key: String, generation: Int) {
        guard generation == self.generation, let sizes = arrived.removeValue(forKey: key) else { return }
        apply(sizes, at: key, generation: generation)
    }

    /// What the disk says is used but no folder accounts for: the sealed
    /// system volume, snapshots, VM/swap, and anything macOS didn't let us read.
    private func updateUnaccounted() async {
        let generation = generation
        guard let level = levels["/"], level.pending == 0, !level.nodes.isEmpty,
              let used = await Task.detached(operation: { LensScanner.usedOnStartupDisk() }).value,
              generation == self.generation, var level = levels["/"] else { return }
        level.nodes.removeAll { $0.title != nil }
        let rest = used - level.nodes.reduce(Int64(0)) { $0 + max(0, $1.size) }
        if rest > 500_000_000 {
            level.nodes.append(LensNode(url: URL(fileURLWithPath: "/System/Volumes"), size: rest, isDirectory: false,
                                        title: "Sistema, snapshots e itens protegidos"))
        }
        level.nodes = Self.sorted(level.nodes)
        levels["/"] = level
    }

    /// Measured items biggest first; ones still being measured after them.
    private static func sorted(_ nodes: [LensNode]) -> [LensNode] {
        nodes.sorted { a, b in
            if a.isMeasured != b.isMeasured { return a.isMeasured }
            if a.isMeasured && a.size != b.size { return a.size > b.size }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    // MARK: - Changes on disk

    /// Takes removed items off every level and fixes the sizes above them,
    /// without measuring the disk again.
    private func filesRemoved(_ urls: [URL]) {
        let paths = PathTree.outermost(urls.map(\.path))
        guard !paths.isEmpty else { return }
        let gone = Set(paths)

        var removed: [String: Int64?] = [:]
        for path in paths { removed.updateValue(knownSize(path), forKey: path) }
        cache.remove(removed)

        var updated = levels
        for key in levels.keys {
            if PathTree.isInside(key, any: gone) { updated[key] = nil; stopMeasuring(key) }
            else { updated[key]?.nodes.removeAll { $0.title == nil && gone.contains($0.url.path) } }
        }
        levels = updated
        syncLevels()

        // Something went into the Trash: its list is out of date.
        let trash = trashFolder.path
        if paths.contains(where: { !PathTree.contains(trash, $0) }) { relist(trash) }
        correct(changed: paths.filter { removed[$0] == .some(nil) }, gone: gone)
    }

    /// Something appeared at `url` or changed inside it (restored from the
    /// Trash, a folder only partly deleted…).
    func contentsChanged(at url: URL) {
        cache.noteChange(url.path)
        relist(url.deletingLastPathComponent().path)
        relist(url.path)
        correct(changed: [url.path], gone: [])
    }

    func refreshTrashSize() {
        let folder = trashFolder
        Task { trashSize = await Task.detached { LensScanner.measure(folder) }.value }
    }

    /// For the checks: waits for the measurements and corrections under way.
    func waitUntilIdle() async {
        for task in running.values { await task.value }
        await corrections?.value
    }

    private func knownSize(_ path: String) -> Int64? {
        if let size = cache.size(of: path) { return size }
        guard let parent = PathTree.parents(of: path).first,
              let node = levels[parent]?.nodes.first(where: { $0.title == nil && $0.url.path == path }), node.isMeasured else { return nil }
        return node.size
    }

    private func stopMeasuring(_ key: String) {
        running.removeValue(forKey: key)?.cancel()
        arrived[key] = nil
    }

    /// Forgets a folder's list; the sizes stay, so listing it again is quick.
    private func relist(_ key: String) {
        guard levels[key] != nil || running[key] != nil else { return }
        stopMeasuring(key)
        levels[key] = nil
        if let current = lastPath.last, current.path == key { measure(current) }
    }

    /// The part of a correction that reads the disk, one at a time. The Trash
    /// is always counted again: trashed files moved there, so the home
    /// folder as a whole didn't shrink.
    private func correct(changed: [String], gone: Set<String>) {
        let previous = corrections, generation = generation, cache = cache, trash = trashFolder
        cache.noteChange(trash.path)
        corrections = Task {
            await previous?.value
            let size = await Task.detached {
                cache.purge(inside: gone)
                cache.recount(around: changed + [trash.path])
                return cache.size(of: trash.path) ?? LensScanner.measure(trash)
            }.value
            trashSize = size
            guard generation == self.generation else { return }
            syncLevels()
            await updateUnaccounted()
        }
    }

    /// Brings the folder sizes on every level in line with the cache.
    private func syncLevels() {
        var updated = levels
        for (key, level) in levels {
            var nodes = level.nodes
            for i in nodes.indices where nodes[i].isDirectory && nodes[i].title == nil && nodes[i].isMeasured {
                if let size = cache.size(of: nodes[i].url.path) { nodes[i].size = size }
            }
            updated[key]?.nodes = Self.sorted(nodes)
        }
        levels = updated
    }
}
