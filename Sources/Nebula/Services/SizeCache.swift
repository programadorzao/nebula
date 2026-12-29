import Foundation

/// Sizes already measured, by path, shared by the measuring tasks. Measuring
/// a folder also records its subfolders a few levels down, so drilling into
/// one is instant instead of walking the same files again.
///
/// It also logs what changed on disk while the walks run: a walk may have
/// counted a file before or after it was removed, so the folders around each
/// change are counted again when the walk ends.
///
/// "Medir de novo" starts a new cache; walks still running keep writing to
/// the old one, which nobody reads any more.
final class SizeCache: @unchecked Sendable {
    private var sizes: [String: Int64] = [:]
    private var changes: [String] = []
    private let lock = NSLock()

    func size(of path: String) -> Int64? {
        lock.withLock { sizes[path] }
    }

    func store(_ new: [String: Int64]) {
        lock.withLock { sizes.merge(new) { _, latest in latest } }
    }

    // MARK: Changes on disk

    /// Position in the log of changes; pass it to `changes(since:inside:)`.
    var mark: Int { lock.withLock { changes.count } }

    func noteChange(_ path: String) {
        lock.withLock { changes.append(path) }
    }

    func changes(since mark: Int, inside root: String) -> [String] {
        lock.withLock { unlockedChanges(since: mark, inside: root) }
    }

    private func unlockedChanges(since mark: Int, inside root: String) -> [String] {
        changes[mark...].filter { PathTree.contains(root, $0) }
    }

    /// Items left the disk (or moved elsewhere). A known size comes off every
    /// folder above; an unknown one (nil) needs `recount(around:)` after.
    func remove(_ removed: [String: Int64?]) {
        lock.withLock {
            for (path, size) in removed {
                changes.append(path)
                sizes[path] = nil
                guard let size else { continue }
                for parent in PathTree.parents(of: path) {
                    if let known = sizes[parent] { sizes[parent] = max(0, known - size) }
                }
            }
        }
    }

    /// Forgets everything inside removed folders. Goes through the whole
    /// table, so not on the main thread.
    func purge(inside removed: Set<String>) {
        guard !removed.isEmpty else { return }
        lock.withLock {
            sizes = sizes.filter { !PathTree.isInside($0.key, any: removed) }
        }
    }

    /// Fixes the sizes around paths that changed by an unknown amount. Only
    /// the nearest measured folder is counted again, mostly from what's
    /// already known about its subfolders; the difference goes up from there.
    func recount(around paths: [String]) {
        let changed = Set(paths)
        var folders: Set<String> = []
        for path in changed {
            if size(of: path) != nil { folders.insert(path) }
            else if let parent = PathTree.parents(of: path).first(where: { size(of: $0) != nil }) { folders.insert(parent) }
        }
        for folder in folders.sorted(by: { $0.count > $1.count }) {
            recount(folder: folder, fromScratch: changed.contains(folder))
        }
    }

    private func recount(folder: String, fromScratch: Bool) {
        let attempts = 5
        for attempt in 1...attempts {
            let mark = self.mark
            let totals: [String: Int64]
            if fromScratch {
                guard let walked = LensScanner.walk(URL(fileURLWithPath: folder)) else { return }
                totals = walked
            } else {
                var sum: Int64 = 0
                for child in LensScanner.contents(of: URL(fileURLWithPath: folder)) {
                    guard let size = LensScanner.size(of: child, cache: self) else { return }
                    sum += size
                }
                totals = [folder: sum]
            }
            let done = lock.withLock { () -> Bool in
                // Something else changed in there meanwhile: count again.
                if attempt < attempts, !unlockedChanges(since: mark, inside: folder).isEmpty { return false }
                let difference = (totals[folder] ?? 0) - (sizes[folder] ?? 0)
                if fromScratch { sizes = sizes.filter { !PathTree.contains(folder, $0.key) } }
                sizes.merge(totals) { _, latest in latest }
                for parent in PathTree.parents(of: folder) {
                    if let known = sizes[parent] { sizes[parent] = max(0, known + difference) }
                }
                return true
            }
            if done { return }
        }
    }
}

/// Path arithmetic on plain strings ("/a/b"), no disk access.
enum PathTree {
    /// Every folder above `path`, nearest first, ending in "/".
    static func parents(of path: String) -> [String] {
        var result: [String] = []
        var rest = path[...]
        while let slash = rest.lastIndex(of: "/") {
            rest = rest[..<slash]
            result.append(rest.isEmpty ? "/" : String(rest))
        }
        return path == "/" ? [] : result
    }

    /// `path` is `folder` or something inside it.
    static func contains(_ folder: String, _ path: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    static func isInside(_ path: String, any folders: Set<String>) -> Bool {
        folders.contains(path) || parents(of: path).contains(where: folders.contains)
    }

    /// Drops paths that are inside another path of the list.
    static func outermost(_ paths: [String]) -> [String] {
        let all = Set(paths)
        return all.filter { !parents(of: $0).contains(where: all.contains) }
    }
}
