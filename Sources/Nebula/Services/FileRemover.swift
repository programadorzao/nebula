import Foundation

/// Does the actual trashing/deleting work off the main thread. `FS.moveToTrash`
/// and `FS.deletePermanently` are plain synchronous calls — fine for a handful
/// of small files, but calling them straight from a `@MainActor` view model
/// blocks the whole UI (no spinner, no animation, the window just freezes)
/// for however long a multi-gigabyte folder takes to remove. Being an actor
/// gives this its own executor, so the work genuinely runs in the background
/// while `onProgress` hops back to the main actor to keep the UI live.
actor FileRemover {
    func moveToTrash(_ urls: [URL], onProgress: (@MainActor (Int, Int, URL) -> Void)? = nil) async -> BulkRemovalResult {
        var result = BulkRemovalResult()
        let total = urls.count
        for (index, url) in urls.enumerated() {
            // Cancelar: stop before the next item; what's done stays done.
            if Task.isCancelled { result.cancelled = true; break }
            await onProgress?(index + 1, total, url)
            do {
                var resulting: NSURL?
                try FS.fm.trashItem(at: url, resultingItemURL: &resulting)
                result.succeeded.append(url)
            } catch {
                result.failures.append(BulkRemovalResult.Failure(url: url, error: error))
            }
        }
        await Self.announce(result)
        return result
    }

    func deletePermanently(_ urls: [URL], onProgress: (@MainActor (Int, Int, URL) -> Void)? = nil) async -> BulkRemovalResult {
        var result = BulkRemovalResult()
        let total = urls.count
        for (index, url) in urls.enumerated() {
            // Cancelar: stop before the next item; what's done stays done.
            if Task.isCancelled { result.cancelled = true; break }
            await onProgress?(index + 1, total, url)
            do {
                try FS.fm.removeItem(at: url)
                result.succeeded.append(url)
            } catch {
                result.failures.append(BulkRemovalResult.Failure(url: url, error: error))
            }
        }
        await Self.announce(result)
        return result
    }

    /// Tells whoever shows sizes (Lupa, Lixeira, widget) that files left
    /// their place, whichever screen removed them.
    @MainActor
    static func announce(_ result: BulkRemovalResult) {
        guard !result.succeeded.isEmpty else { return }
        NotificationCenter.default.post(name: .nebulaFilesRemoved, object: result.succeeded)
    }
}

extension Notification.Name {
    /// `object` is the `[URL]` that was trashed or deleted. Posted on main.
    static let nebulaFilesRemoved = Notification.Name("nebula.filesRemoved")
}
