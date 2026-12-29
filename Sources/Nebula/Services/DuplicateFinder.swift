import Foundation
import CryptoKit

struct DuplicateScan {
    var groups: [DuplicateGroup] = []
    /// Files and folders that are only in iCloud; reading them would download.
    var onlyInCloud = 0
    /// Packages and project folders left out.
    var skippedFolders = 0
    var unreadable = 0

    var skippedSummary: String? {
        var parts: [String] = []
        if skippedFolders > 0 { parts.append(L("\(skippedFolders) \(skippedFolders == 1 ? L("pacote ou pasta") : L("pacotes e pastas")) de projeto")) }
        if onlyInCloud > 0 { parts.append(L("\(onlyInCloud) só no iCloud")) }
        if unreadable > 0 { parts.append(L("\(unreadable) sem permissão de leitura")) }
        return parts.isEmpty ? nil : L("Ficaram de fora: ") + parts.joined(separator: ", ") + "."
    }
}

/// Finds byte-identical files across the chosen folders.
/// Three increasingly expensive sieves, each only run on survivors of the last:
/// same size -> same hash of the first 64 KB -> same full-file hash.
/// A file counts once however many paths lead to it.
actor DuplicateFinder {
    /// Matched by exact name. Removing "copies" in here breaks projects, and
    /// everything in them can be generated or downloaded again.
    static let projectFolders: Set<String> = [
        "node_modules", "bower_components", "Pods", "Carthage", "DerivedData",
        "build", "dist", "target", "venv", "__pycache__",
        ".git", ".svn", ".hg", ".build", ".swiftpm", ".gradle", ".next", ".nuxt", ".turbo",
        ".cache", ".venv", ".tox", ".dart_tool", ".terraform",
    ]

    /// nil when cancelled.
    func scan(
        roots: [URL], includeSkipped: Bool = false, rule: DuplicateKeepRule = .oldest,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async -> DuplicateScan? {
        var scan = DuplicateScan()
        var lastReport = Date.distantPast
        func report(_ text: @autoclosure () -> String) {
            guard let onProgress, Date().timeIntervalSince(lastReport) > 0.15 else { return }
            lastReport = Date()
            onProgress(text())
        }

        var found: [(paths: [URL], stamp: FileStamp)] = []
        var indexByIdentity: [FileIdentity: Int] = [:]
        var visitedFolders = Set<FileIdentity>()

        for root in roots.map(FileWalk.canonical) {
            scan.unreadable += FileWalk.walk(root) { url, stamp, isRoot in
                if stamp.isDirectory {
                    // The folder the user picked is always read, even if it is
                    // hidden or called "build".
                    if !isRoot {
                        if Self.projectFolders.contains(url.lastPathComponent) || FileWalk.isPackage(url) {
                            guard includeSkipped else { scan.skippedFolders += 1; return .skipChildren }
                        } else if FileWalk.isHidden(url, stamp) {
                            return .skipChildren
                        }
                    }
                    if stamp.isDataless { scan.onlyInCloud += 1; return .skipChildren }
                    // Overlapping folders: already walked from another root.
                    return visitedFolders.insert(stamp.identity).inserted ? .next : .skipChildren
                }
                guard stamp.isRegular, stamp.size > 0, !FileWalk.isHidden(url, stamp) else { return .next }
                if stamp.isDataless { scan.onlyInCloud += 1; return .next }
                if let i = indexByIdentity[stamp.identity] {
                    if !found[i].paths.contains(url) { found[i].paths.append(url) }
                } else {
                    indexByIdentity[stamp.identity] = found.count
                    found.append((paths: [url], stamp: stamp))
                }
                report(L("\(found.count) arquivos encontrados"))
                return .next
            }
            if Task.isCancelled { return nil }
        }

        let sameSize = Dictionary(grouping: found, by: \.stamp.size).values.filter { $0.count > 1 }
        let total = sameSize.reduce(0) { $0 + $1.count }
        var done = 0
        do {
            for group in sameSize {
                var byHead: [String: [(paths: [URL], stamp: FileStamp)]] = [:]
                for file in group {
                    done += 1
                    report(L("Comparando \(done) de \(total)"))
                    if let hash = try Self.hash(file, limit: FileHash.headLength, in: &scan) { byHead[hash, default: []].append(file) }
                }
                for (head, files) in byHead where files.count > 1 {
                    var byContent: [String: [DuplicateFile]] = [:]
                    for file in files {
                        report(L("Comparando \(done) de \(total)"))
                        // The first 64 KB already are the whole small file.
                        let isWhole = file.stamp.size <= Int64(FileHash.headLength)
                        guard let hash = isWhole ? head : try Self.hash(file, limit: nil, in: &scan) else { continue }
                        let added = (try? file.paths[0].resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
                        byContent[hash, default: []].append(DuplicateFile(paths: file.paths, stamp: file.stamp, added: added))
                    }
                    scan.groups += byContent.compactMap { hash, files in
                        DuplicateGroup(hash: hash, files: files.sorted { $0.url.path < $1.url.path }, rule: rule)
                    }
                }
            }
        } catch {
            return nil // only cancellation gets here
        }
        if Task.isCancelled { return nil }
        scan.groups.sort { $0.size != $1.size ? $0.size > $1.size : $0.hash < $1.hash }
        return scan
    }

    /// nil when it can't be read, or changed since the walk: the hash must
    /// belong to the stamp the removal will compare with.
    private static func hash(_ file: (paths: [URL], stamp: FileStamp), limit: Int?, in scan: inout DuplicateScan) throws -> String? {
        let url = file.paths[0]
        guard let now = FileStamp(url), !now.isDataless, now.isUnchanged(since: file.stamp) else { return nil }
        do {
            let hash = try FileHash.sha256(url, limit: limit)
            return FileStamp(url)?.isUnchanged(since: file.stamp) == true ? hash : nil
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            scan.unreadable += 1
            return nil
        }
    }
}

enum FileHash {
    static let headLength = 64 * 1024

    static func full(_ url: URL) throws -> String { try sha256(url, limit: nil) }

    /// Throws on read errors, and `CancellationError` when the Task is cancelled.
    static func sha256(_ url: URL, limit: Int?) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var left = limit ?? .max
        while left > 0 {
            try Task.checkCancellation()
            // Without the pool, every chunk of a huge file stays in memory.
            let count = try autoreleasepool { () -> Int in
                guard let chunk = try handle.read(upToCount: min(left, 1 << 20)), !chunk.isEmpty else { return 0 }
                hasher.update(data: chunk)
                return chunk.count
            }
            if count == 0 { break }
            left -= count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
