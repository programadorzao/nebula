import CoreServices
import Foundation

/// Walks a folder looking for files at or above a minimum size. Packages
/// (apps, photo libraries, virtual machines) count as one item with their
/// total size: their inner files are not the user's to pick. Read-only.
actor LargeFilesScanner {

    /// nil when cancelled.
    func scan(root: URL, minimumSize: Int64, includeLibrary: Bool = false) async -> [LargeFile]? {
        let root = FileWalk.canonical(root)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        var results: [LargeFile] = []
        var linked = Set<FileIdentity>()

        FileWalk.walk(root) { url, stamp, isRoot in
            var size = stamp.allocated
            let isPackage: Bool
            if stamp.isDirectory {
                if isRoot { return .next }
                if url.path == library.path {
                    return includeLibrary && !stamp.isDataless ? .next : .skipChildren
                }
                if stamp.isDataless || FileWalk.isHidden(url, stamp) { return .skipChildren }
                isPackage = FileWalk.isPackage(url)
                guard isPackage else { return .next }
                size = FileWalk.allocatedSize(of: url)
            } else {
                isPackage = false
                guard stamp.isRegular, !FileWalk.isHidden(url, stamp) else { return .next }
            }
            let after: FileWalk.Step = isPackage ? .skipChildren : .next
            guard size >= minimumSize else { return after }
            if !isPackage, stamp.linkCount > 1, !linked.insert(stamp.identity).inserted { return after }
            results.append(LargeFile(
                url: url, size: size, stamp: stamp,
                lastUsed: Self.lastUsed(url),
                kind: isPackage ? .package : FileKind.classify(url),
                inLibrary: FileWalk.isInside(url, library)
            ))
            return after
        }
        if Task.isCancelled { return nil }
        return results.sorted { $0.size > $1.size }
    }

    /// Spotlight's "last opened". Slow, so only asked for files already known
    /// to be large. nil when never opened or not indexed.
    private static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
