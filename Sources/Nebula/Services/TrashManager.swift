import Foundation

/// One Trash folder: the user's own, or this user's part of an external disk.
struct TrashLocation: Hashable {
    let folder: URL
    /// Nil for the Mac's own Trash.
    var diskName: String?
}

struct TrashItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let size: Int64
    /// The external disk it's on; nil for the Mac's own Trash.
    var diskName: String?
}

struct TrashInfo {
    var items: [TrashItem] = []
    /// False when macOS refused to even list ~/.Trash — almost always missing
    /// Full Disk Access, not an actually-empty Trash.
    var hasAccess: Bool = true
    /// External disks whose Trash macOS didn't let us read.
    var unreadableDisks: [String] = []
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

enum TrashRestoreError: LocalizedError {
    case insideTrash
    var errorDescription: String? { L("Escolha uma pasta fora da Lixeira.") }
}

actor TrashManager {
    /// Fixed locations are for the checks; normally they're looked up on
    /// every scan, since disks come and go.
    private let fixedLocations: [TrashLocation]?

    init(locations: [TrashLocation]? = nil) { fixedLocations = locations }

    func scan() async -> TrashInfo {
        var info = TrashInfo()
        for location in fixedLocations ?? Self.currentLocations() {
            do {
                // Hidden items take space too; .DS_Store is Finder's own
                // bookkeeping and it doesn't show that one either.
                let contents = try FS.fm.contentsOfDirectory(at: location.folder, includingPropertiesForKeys: [.isDirectoryKey])
                    .filter { $0.lastPathComponent != ".DS_Store" }
                info.items += contents.map { TrashItem(url: $0, size: LensScanner.measure($0), diskName: location.diskName) }
            } catch {
                // Not existing yet (never used) is fine; anything else
                // (permission denied) means macOS is withholding access.
                if (error as NSError).code == NSFileReadNoSuchFileError { continue }
                if let name = location.diskName { info.unreadableDisks.append(name) } else { info.hasAccess = false }
            }
        }
        info.items.sort { $0.size > $1.size }
        return info
    }

    /// The Mac's Trash, plus `.Trashes/<uid>` on each other disk.
    static func currentLocations() -> [TrashLocation] {
        var locations = [TrashLocation(folder: FS.home.appendingPathComponent(".Trash"))]
        let keys: [URLResourceKey] = [.volumeNameKey]
        for volume in FS.fm.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] where volume.path != "/" {
            let folder = volume.appendingPathComponent(".Trashes/\(getuid())")
            guard FS.exists(folder) else { continue }
            let name = (try? volume.resourceValues(forKeys: Set(keys)))?.volumeName ?? volume.lastPathComponent
            locations.append(TrashLocation(folder: folder, diskName: name))
        }
        return locations
    }

    /// Moves an item out of the Trash into `folder`. Never replaces anything:
    /// if the name is taken, it gets a number. Where it came from isn't
    /// known — only Finder keeps that, with no public API — so the user picks.
    func restore(_ item: TrashItem, to folder: URL) throws -> URL {
        let trash = item.url.deletingLastPathComponent()
        guard !PathTree.contains(trash.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path) else {
            throw TrashRestoreError.insideTrash
        }
        let destination = Self.freeName(for: item.url.lastPathComponent, in: folder)
        // Fails by itself if something took the name in the meantime.
        try FS.fm.moveItem(at: item.url, to: destination)
        return destination
    }

    /// "foto.jpg", or "foto 2.jpg", "foto 3.jpg"… when it already exists.
    static func freeName(for name: String, in folder: URL) -> URL {
        // attributesOfItem, unlike fileExists, also sees a broken link.
        func isTaken(_ url: URL) -> Bool { (try? FS.fm.attributesOfItem(atPath: url.path)) != nil }
        let first = folder.appendingPathComponent(name)
        guard isTaken(first) else { return first }
        let ext = (name as NSString).pathExtension, base = (name as NSString).deletingPathExtension
        for number in 2... {
            let url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            if !isTaken(url) { return url }
        }
        return first
    }
}
