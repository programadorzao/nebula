import Foundation

struct VerifiedRemovalResult {
    enum SkipReason: Equatable {
        case missing, changed, onlyInCloud
        case keeperMissing, keeperChanged, keeperOnlyInCloud, sameFileAsKeeper
        case unreadable
        case failed(String)

        var text: String {
            switch self {
            case .missing: return L("não está mais no lugar")
            case .changed: return L("mudou depois da busca")
            case .onlyInCloud: return L("está só no iCloud, não deu para conferir")
            case .keeperMissing: return L("a cópia que ficaria não existe mais")
            case .keeperChanged: return L("a cópia que ficaria não tem mais o mesmo conteúdo")
            case .keeperOnlyInCloud: return L("a cópia que ficaria está só no iCloud, não deu para conferir")
            case .sameFileAsKeeper: return L("é o mesmo arquivo que ficaria")
            case .unreadable: return L("não deu para ler e conferir")
            case .failed(let why): return why
            }
        }
    }

    struct Skipped {
        let url: URL
        let reason: SkipReason
    }

    var removed: [URL] = []
    var skipped: [Skipped] = []
    var cancelled = false
}

/// Removes files one at a time, looking at the disk again right before each
/// one: the list on screen may be minutes old, and here a stale list can cost
/// the only copy of something.
actor VerifiedRemover {
    typealias Progress = @MainActor (Int, Int, URL) -> Void

    func removeDuplicates(_ removals: [DuplicateRemoval], permanently: Bool, onProgress: Progress? = nil) async -> VerifiedRemovalResult {
        // Keeper hashes stay valid while the keeper's stamp (which includes
        // the inode change time) is identical, so ten copies of a 5 GB file
        // don't read the kept one ten times.
        var keeperHashes: [URL: (stamp: FileStamp, hash: String)] = [:]
        return await run(removals, url: \.file.url, permanently: permanently, onProgress: onProgress) { removal in
            try Self.check(removal, keeperHashes: &keeperHashes)
        }
    }

    func removeLargeFiles(_ files: [LargeFile], permanently: Bool, onProgress: Progress? = nil) async -> VerifiedRemovalResult {
        await run(files, url: \.url, permanently: permanently, onProgress: onProgress) { file in
            guard let now = FileStamp(file.url) else { return .missing }
            // A package's own folder date says nothing about its contents, so
            // for packages only "is it still that one" can be checked.
            let same = file.stamp.isDirectory
                ? now.isDirectory && now.identity == file.stamp.identity
                : now.isUnchanged(since: file.stamp)
            return same ? nil : .changed
        }
    }

    private func run<Item>(
        _ items: [Item], url: (Item) -> URL, permanently: Bool, onProgress: Progress?,
        check: (Item) throws -> VerifiedRemovalResult.SkipReason?
    ) async -> VerifiedRemovalResult {
        var result = VerifiedRemovalResult()
        for (index, item) in items.enumerated() {
            if Task.isCancelled { result.cancelled = true; break }
            let target = url(item)
            await onProgress?(index + 1, items.count, target)
            do {
                if let reason = try check(item) {
                    result.skipped.append(.init(url: target, reason: reason))
                    continue
                }
            } catch is CancellationError {
                result.cancelled = true
                break
            } catch {
                result.skipped.append(.init(url: target, reason: .unreadable))
                continue
            }
            let outcome = permanently ? FS.deletePermanently([target]) : FS.moveToTrash([target])
            if let failure = outcome.failures.first {
                result.skipped.append(.init(url: target, reason: .failed(failure.error.localizedDescription)))
            } else {
                result.removed.append(target)
            }
        }
        var announced = BulkRemovalResult()
        announced.succeeded = result.removed
        await FileRemover.announce(announced)
        return result
    }

    /// nil when it is safe to remove `removal.file`: both files read just now,
    /// both with the content found in the scan, and not one and the same.
    private static func check(
        _ removal: DuplicateRemoval, keeperHashes: inout [URL: (stamp: FileStamp, hash: String)]
    ) throws -> VerifiedRemovalResult.SkipReason? {
        let file = removal.file, keeper = removal.keeper
        guard let fileNow = FileStamp(file.url) else { return .missing }
        guard fileNow.isRegular, fileNow.isUnchanged(since: file.stamp) else { return .changed }
        guard !fileNow.isDataless else { return .onlyInCloud }

        guard let keeperNow = FileStamp(keeper.url) else { return .keeperMissing }
        guard keeperNow.isRegular else { return .keeperChanged }
        guard !keeperNow.isSameFile(as: fileNow) else { return .sameFileAsKeeper }
        guard !keeperNow.isDataless else { return .keeperOnlyInCloud }
        guard keeperNow.size == fileNow.size else { return .keeperChanged }

        let keeperHash: String
        if let known = keeperHashes[keeper.url], known.stamp == keeperNow {
            keeperHash = known.hash
        } else {
            keeperHash = try FileHash.full(keeper.url)
            keeperHashes[keeper.url] = (keeperNow, keeperHash)
        }
        guard keeperHash == removal.hash else { return .keeperChanged }
        guard try FileHash.full(file.url) == removal.hash else { return .changed }

        // Hashing a big file takes a while: neither may have moved meanwhile.
        guard FileStamp(keeper.url) == keeperNow else { return .keeperChanged }
        guard FileStamp(file.url) == fileNow else { return .changed }
        return nil
    }
}
