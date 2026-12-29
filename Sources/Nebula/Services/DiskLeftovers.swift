import Foundation

/// The small files macOS scatters on external disks: `.DS_Store` (Finder's
/// window settings) and AppleDouble `._name` files (extra details of `name`
/// on disks that can't store them, like exFAT).
enum DiskLeftovers {
    struct Found: Equatable {
        var files: [URL] = []
        var size: Int64 = 0
    }

    /// The system's own folders on a disk (its Trash, the Spotlight index…)
    /// and Time Machine backups: not walked.
    private static let skipped: Set<String> = [
        ".Trashes", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100", ".TemporaryItems", "Backups.backupdb",
    ]
    private static let skippedExtensions: Set<String> = ["backup", "previous", "inprogress", "interrupted"]

    /// Nil when cancelled. Doesn't look inside apps and other packages: there
    /// a `._` file can carry part of the app's signature.
    ///
    /// Uses fts because FileManager's enumerator leaves `._` files out,
    /// even when asked for hidden files.
    static func find(on volume: URL) -> Found? {
        guard let root = strdup(volume.path) else { return Found() }
        defer { free(root) }
        var paths: [UnsafeMutablePointer<CChar>?] = [root, nil]
        // Never follows links or walks into another disk mounted inside.
        guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return Found() }
        defer { fts_close(walk) }

        var found = Found()
        while let entry = fts_read(walk) {
            if Task.isCancelled { return nil }
            let level = Int(entry.pointee.fts_level)
            guard level > 0 else { continue }
            let kind = Int32(entry.pointee.fts_info)
            guard kind == FTS_D || kind == FTS_F else { continue }
            let url = URL(fileURLWithPath: String(cString: entry.pointee.fts_path), isDirectory: kind == FTS_D)
            if kind == FTS_D {
                let name = url.lastPathComponent, ext = url.pathExtension
                if skipped.contains(name) || (level == 1 && skippedExtensions.contains(ext))
                    || (!ext.isEmpty && (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true) {
                    fts_set(walk, entry, FTS_SKIP)
                }
            } else if isLeftover(url) {
                found.files.append(url)
                found.size += Int64(entry.pointee.fts_statp.pointee.st_blocks) * 512
            }
        }
        // `._` first: deleting `.DS_Store` takes its own `._.DS_Store` along,
        // which would then look like a failure.
        let isDouble = { (url: URL) in url.lastPathComponent.hasPrefix("._") }
        found.files = found.files.filter(isDouble) + found.files.filter { !isDouble($0) }
        return found
    }

    /// Checked again right before deleting, since these skip the Trash.
    static func isLeftover(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard name == ".DS_Store" || name.hasPrefix("._"),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return false }
        return name == ".DS_Store" || isAppleDouble(url)
    }

    /// The name alone isn't proof: the format starts with 0x00051607.
    static func isAppleDouble(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data([0x00, 0x05, 0x16, 0x07])
    }
}
