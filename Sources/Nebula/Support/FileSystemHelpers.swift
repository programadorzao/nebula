import Foundation

/// Small collection of filesystem utilities shared by every scanner.
/// Everything here only reads the disk, except `moveToTrash` /
/// `deletePermanently`, which always require an explicit, user-confirmed call.
enum FS {
    static let fm = FileManager.default

    static var home: URL { fm.homeDirectoryForCurrentUser }

    static func library(_ subpath: String) -> URL {
        home.appendingPathComponent("Library/\(subpath)", isDirectory: true)
    }

    /// Returns true if the path exists (file or directory).
    static func exists(_ url: URL) -> Bool {
        fm.fileExists(atPath: url.path)
    }

    /// Total allocated size of a file or directory tree, in bytes.
    /// Directories are walked with a bounded, cancellable enumerator so a huge
    /// tree (e.g. node_modules) never blocks the caller forever. Hidden files
    /// count: they go away with the folder, and a pnpm node_modules is almost
    /// entirely inside `.pnpm`.
    static func allocatedSize(of url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }

        if !isDir.boolValue {
            return fileSize(url)
        }

        var total: Int64 = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        for case let fileURL as URL in enumerator {
            if Task.isCancelled { break }
            total += fileSize(fileURL)
        }
        return total
    }

    static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        if let allocated = values?.totalFileAllocatedSize { return Int64(allocated) }
        if let size = values?.fileSize { return Int64(size) }
        return (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        fm.fileExists(atPath: url.path, isDirectory: &isDir)
        return isDir.boolValue
    }

    /// Lists the immediate children of a directory, ignoring entries it can't read.
    static func children(of url: URL) -> [URL] {
        (try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    /// Recursively finds directories whose name matches `names`, stopping the
    /// descent as soon as a match is found (so it reports top-level `node_modules`,
    /// not the ones nested inside it too).
    static func findDirectories(named names: Set<String>, under roots: [URL], maxDepth: Int = 10) -> [URL] {
        findDirectories(
            under: roots,
            maxDepth: maxDepth,
            match: { url, _ in names.contains(url.lastPathComponent) },
            enter: { !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent != "Library" }
        )
    }

    /// The general form: `match` gets each directory plus the names of
    /// everything beside it, `enter` says whether to look inside one that
    /// didn't match. Never follows links, never enters packages, and stops as
    /// soon as the Task is cancelled. Overlapping roots report a match once.
    static func findDirectories(
        under roots: [URL],
        maxDepth: Int = 10,
        match: (URL, Set<String>) -> Bool,
        enter: (URL) -> Bool
    ) -> [URL] {
        var results: [URL] = []
        var visited: Set<String> = []
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]

        // `path` is spelled from the resolved root down: listings may answer
        // with /private/var where the root says /var.
        func walk(_ dir: URL, path: String, depth: Int) {
            if depth > maxDepth || Task.isCancelled || !visited.insert(path).inserted { return }
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys), options: []) else { return }
            let names = Set(entries.map(\.lastPathComponent))
            for entry in entries {
                if Task.isCancelled { return }
                guard let values = try? entry.resourceValues(forKeys: keys),
                      values.isDirectory == true, values.isSymbolicLink != true else { continue }
                if match(entry, names) {
                    results.append(entry)
                } else if values.isPackage != true && enter(entry) {
                    walk(entry, path: path + "/" + entry.lastPathComponent, depth: depth + 1)
                }
            }
        }

        // Deepest first, so a folder inside another chosen one keeps its own
        // full depth instead of being cut short by the outer walk.
        let resolved = roots.map { $0.resolvingSymlinksInPath() }
            .sorted { $0.pathComponents.count > $1.pathComponents.count }
        for root in resolved { walk(root, path: root.path, depth: 0) }
        return results
    }

    /// Moves every URL to the Trash, one at a time. A failure on one item
    /// (permissions, already moved, in use…) never stops the rest — every URL
    /// gets its own attempt, and the result says exactly which succeeded and
    /// which didn't, and why.
    @discardableResult
    static func moveToTrash(_ urls: [URL]) -> BulkRemovalResult {
        var result = BulkRemovalResult()
        for url in urls {
            do {
                var resulting: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resulting)
                result.succeeded.append(url)
            } catch {
                result.failures.append(BulkRemovalResult.Failure(url: url, error: error))
            }
        }
        return result
    }

    /// Permanently deletes every URL, one at a time, the same fail-independently
    /// way as `moveToTrash`. Irreversible — callers must confirm first.
    @discardableResult
    static func deletePermanently(_ urls: [URL]) -> BulkRemovalResult {
        var result = BulkRemovalResult()
        for url in urls {
            do {
                try fm.removeItem(at: url)
                result.succeeded.append(url)
            } catch {
                result.failures.append(BulkRemovalResult.Failure(url: url, error: error))
            }
        }
        return result
    }
}

/// The outcome of a bulk remove/trash operation: exactly which URLs made it
/// and which didn't, so the UI can say "8 de 10 removidos" instead of either
/// silently stopping or silently claiming success.
struct BulkRemovalResult {
    struct Failure {
        let url: URL
        let error: Error
    }

    var succeeded: [URL] = []
    var failures: [Failure] = []
    /// The user pressed Cancelar before the end; the rest was left alone.
    var cancelled = false

    var attempted: Int { succeeded.count + failures.count }
    var hasFailures: Bool { !failures.isEmpty }
}
