import Foundation

/// One level at a time: the size of every immediate child of a folder, so the
/// UI can let people drill down to find what's actually taking up the space.
///
/// Starts at "/" so it covers the whole Mac, not just the home folder. Hidden
/// items count too (`~/.npm`, `/private`, `/usr`…) — they're real space.
enum LensScanner {
    /// Paths that would count something twice or that aren't this disk:
    /// `/System/Volumes` holds the Data volume again (what `/Users`,
    /// `/Applications`… already point to through firmlinks) plus VM/Preboot;
    /// `/Volumes` are other disks; the rest are virtual.
    /// `/.nofollow`, `/.resolve`, `/.vol`… are virtual views of the whole
    /// disk again (newer macOS has `/.nofollow` mirroring "/").
    static let excluded: Set<String> = ["/System/Volumes", "/Volumes", "/dev", "/net", "/home", "/private/var/vm",
                                        "/.nofollow", "/.resolve", "/.vol", "/.file"]

    static var root: URL { URL(fileURLWithPath: "/", isDirectory: true) }

    static func children(of folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        )) ?? []
        return items.filter { url in
            let path = url.standardizedFileURL.path
            if excluded.contains(path) { return false }
            // Dot-entries right under "/" are all virtual/system plumbing.
            if folder.path == "/" && url.lastPathComponent.hasPrefix(".") { return false }
            // Symlinks (/etc, /tmp, /var → /private/…) would count the same data twice.
            let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            return !isLink && url.lastPathComponent != ".DS_Store"
        }
    }

    /// What the walks count inside a folder: everything but the excluded paths.
    static func contents(of folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? [])
            .filter { !excluded.contains($0.path) }
    }

    /// Doesn't follow links: a link to a folder is just a small file.
    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    /// A folder's rows, with the sizes already known filled in. Files get
    /// theirs right here; only folders need a walk.
    static func list(_ folder: URL, cache: SizeCache) -> [LensNode] {
        let home = FS.home.path, appBundle = Bundle.main.bundleURL.path
        let insidePackage = TrashProtection.isInsidePackage(folder)
        return children(of: folder).map { url in
            let isFolder = isDirectory(url)
            return LensNode(
                url: url,
                size: isFolder ? cache.size(of: url.path) ?? -1 : max(0, FS.fileSize(url)),
                isDirectory: isFolder,
                protection: TrashProtection.reason(path: url.path, home: home, appBundle: appBundle, insidePackage: insidePackage)
            )
        }
    }

    private static let cacheDepth = 4

    /// Allocated size of an item, from the cache when it's there. Nil when
    /// cancelled halfway.
    static func size(of url: URL, cache: SizeCache) -> Int64? {
        guard isDirectory(url) else { return max(0, FS.fileSize(url)) }
        if let known = cache.size(of: url.path) { return known }
        let mark = cache.mark
        guard let totals = walk(url) else { return nil }
        cache.store(totals)
        // The walk may or may not have seen what changed while it ran.
        let changed = cache.changes(since: mark, inside: url.path)
        if !changed.isEmpty {
            cache.purge(inside: Set(changed.filter { !FS.exists(URL(fileURLWithPath: $0)) }))
            cache.recount(around: changed)
        }
        return cache.size(of: url.path) ?? totals[url.path] ?? 0
    }

    /// Allocated size of an item counted now, hidden files included.
    static func measure(_ url: URL) -> Int64 {
        isDirectory(url) ? walk(url)?[url.path] ?? 0 : max(0, FS.fileSize(url))
    }

    /// Adds up a whole tree, hidden files included, without stepping into the
    /// excluded paths. Returns the folder's total and the totals of its
    /// subfolders up to `cacheDepth` levels down; nil when cancelled.
    static func walk(_ url: URL) -> [String: Int64]? {
        let rootPath = url.path
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey, .isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }
        ) else { return [rootPath: 0] }

        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var total: Int64 = 0
        var subTotals: [String: Int64] = [:]
        for case let item as URL in enumerator {
            if Task.isCancelled { return nil }
            let values = try? item.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if excluded.contains(item.path) { enumerator.skipDescendants() }
                continue
            }
            let fileSize = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            total += fileSize

            // Credit the file to each of its parent folders, up to cacheDepth
            // levels below this one.
            let path = item.path
            guard path.hasPrefix(prefix) else { continue }
            let parts = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: true)
            guard parts.count > 1 else { continue }
            var folder = prefix
            for part in parts.prefix(min(cacheDepth, parts.count - 1)) {
                folder += part
                subTotals[folder, default: 0] += fileSize
                folder += "/"
            }
        }
        subTotals[rootPath] = total
        return subTotals
    }

    /// Space physically taken on the startup disk. Purgeable data counts as
    /// used here, unlike on the Discos screen: the files are still there.
    static func usedOnStartupDisk() -> Int64? {
        DiskSpace.read(root).map { $0.used + $0.purgeable }
    }

    /// Full Disk Access check: this folder is only readable with it.
    static var hasFullDiskAccess: Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: "/Library/Application Support/com.apple.TCC")) != nil
    }
}
