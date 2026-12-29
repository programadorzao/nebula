import Foundation

/// Which file it is, whatever path leads to it: hard links, symlinked folders
/// and overlapping folders all give the same identity.
struct FileIdentity: Hashable {
    let volume: Int32
    let inode: UInt64
}

/// What `lstat` says about a path at one moment. Never opens the file, so it
/// can't trigger an iCloud download.
struct FileStamp: Equatable {
    let identity: FileIdentity
    let size: Int64
    let allocated: Int64
    let modifiedNs: Int64
    let changedNs: Int64
    let linkCount: Int
    let isRegular: Bool
    let isDirectory: Bool
    let isHiddenFlag: Bool
    /// Only the name is on this Mac; reading it would download the contents.
    let isDataless: Bool

    init(_ s: stat) {
        identity = FileIdentity(volume: s.st_dev, inode: s.st_ino)
        size = Int64(s.st_size)
        allocated = Int64(s.st_blocks) * 512
        modifiedNs = Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec)
        changedNs = Int64(s.st_ctimespec.tv_sec) * 1_000_000_000 + Int64(s.st_ctimespec.tv_nsec)
        linkCount = Int(s.st_nlink)
        isRegular = s.st_mode & S_IFMT == S_IFREG
        isDirectory = s.st_mode & S_IFMT == S_IFDIR
        isHiddenFlag = s.st_flags & UInt32(UF_HIDDEN) != 0
        isDataless = s.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// nil when there is nothing at that path (or it can't be reached).
    init?(_ url: URL) {
        var s = stat()
        guard lstat(url.path, &s) == 0 else { return nil }
        self.init(s)
    }

    var modified: Date { Date(timeIntervalSince1970: Double(modifiedNs) / 1_000_000_000) }

    /// Same file, same size, same modification date as when it was scanned.
    func isUnchanged(since old: FileStamp) -> Bool {
        identity == old.identity && isRegular == old.isRegular && isDirectory == old.isDirectory
            && size == old.size && modifiedNs == old.modifiedNs
    }

    /// Two paths that lead to one file. The second half covers one disk or
    /// network share mounted twice, where the volume number differs: separate
    /// copies never share inode and every timestamp to the nanosecond.
    func isSameFile(as other: FileStamp) -> Bool {
        identity == other.identity
            || (identity.inode == other.identity.inode && size == other.size
                && modifiedNs == other.modifiedNs && changedNs == other.changedNs)
    }
}

/// Folder walk shared by Duplicados and Grandes e Antigos. Built on `fts`
/// because it hands over the `lstat` data and asks before opening a folder,
/// which is what keeps iCloud-only folders from being downloaded.
enum FileWalk {
    enum Step { case next, skipChildren, stop }

    /// Real path, with symbolic links in it resolved.
    static func canonical(_ url: URL) -> URL {
        guard let real = realpath(url.path, nil) else { return url }
        defer { free(real) }
        return URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let path = url.path, base = folder.path
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    static func isHidden(_ url: URL, _ stamp: FileStamp) -> Bool {
        stamp.isHiddenFlag || url.lastPathComponent.hasPrefix(".")
    }

    /// The extensions are for packages whose app isn't installed, which macOS
    /// then reports as plain folders.
    static func isPackage(_ url: URL) -> Bool {
        if packageExtensions.contains(url.pathExtension.lowercased()) { return true }
        return (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
    }

    private static let packageExtensions: Set<String> = [
        "app", "photoslibrary", "pvm", "vmwarevm", "utm", "sparsebundle", "imovielibrary", "fcpbundle",
    ]

    /// Visits files and folders under `root`, `root` included, never following
    /// symbolic links. Returns how many folders or files could not be read.
    /// Stops on its own when the Task is cancelled.
    @discardableResult
    static func walk(_ root: URL, visit: (_ url: URL, _ stamp: FileStamp, _ isRoot: Bool) -> Step) -> Int {
        guard let path = strdup(root.path) else { return 1 }
        defer { free(path) }
        var argv: [UnsafeMutablePointer<CChar>?] = [path, nil]
        guard let tree = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return 1 }
        defer { fts_close(tree) }

        var unreadable = 0
        while !Task.isCancelled, let entry = fts_read(tree) {
            switch Int32(entry.pointee.fts_info) {
            case FTS_D, FTS_F:
                let step = autoreleasepool { () -> Step in
                    let stamp = FileStamp(entry.pointee.fts_statp.pointee)
                    let url = URL(fileURLWithPath: String(cString: entry.pointee.fts_path), isDirectory: stamp.isDirectory)
                    return visit(url, stamp, entry.pointee.fts_level == 0)
                }
                if step == .stop { return unreadable }
                if step == .skipChildren { fts_set(tree, entry, FTS_SKIP) }
            case FTS_DNR, FTS_ERR, FTS_NS:
                unreadable += 1
            default:
                break
            }
        }
        return unreadable
    }

    /// Space a folder takes on disk, hidden files included, each hard-linked
    /// file counted once.
    static func allocatedSize(of folder: URL) -> Int64 {
        var total: Int64 = 0
        var linked = Set<FileIdentity>()
        walk(folder) { _, stamp, _ in
            if stamp.isDirectory { return stamp.isDataless ? .skipChildren : .next }
            if stamp.linkCount > 1, !linked.insert(stamp.identity).inserted { return .next }
            total += stamp.allocated
            return .next
        }
        return total
    }
}
