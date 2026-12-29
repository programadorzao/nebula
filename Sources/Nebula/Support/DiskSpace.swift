import Foundation

/// The one account of free space, for the app and the disk widget.
///
/// "Free" is what macOS offers for something the user asked for: the empty
/// space plus what it clears by itself when needed (purgeable: snapshots,
/// iCloud copies, caches). It's the number Finder and Settings show.
///
/// Compiled into both the app and the widget extension — Foundation only.
struct DiskSpace: Equatable {
    let total: Int64
    let free: Int64
    /// The part of `free` still holding purgeable data right now.
    let purgeable: Int64

    var used: Int64 { max(0, total - free) }
    /// 0...1. Every bar and ring means "used".
    var usedFraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }

    /// `forImportantUse` comes back 0 on volumes that don't support it
    /// (exFAT, network…), so it only counts when it adds to `freeNow`.
    init(total: Int64, freeNow: Int64, forImportantUse: Int64?) {
        self.total = max(0, total)
        free = min(self.total, max(freeNow, forImportantUse ?? 0))
        purgeable = max(0, free - freeNow)
    }

    static func read(_ volume: URL) -> DiskSpace? {
        // A new URL: resource values are cached per URL object.
        let url = URL(fileURLWithPath: volume.path, isDirectory: true)
        if let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
           let total = v.volumeTotalCapacity, total > 0, let freeNow = v.volumeAvailableCapacity {
            return DiskSpace(total: Int64(total), freeNow: Int64(freeNow), forImportantUse: v.volumeAvailableCapacityForImportantUsage)
        }
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: volume.path),
              let total = (attrs[.systemSize] as? NSNumber)?.int64Value, total > 0,
              let freeNow = (attrs[.systemFreeSize] as? NSNumber)?.int64Value else { return nil }
        return DiskSpace(total: total, freeNow: freeNow, forImportantUse: nil)
    }

    /// Worth a mention only when it shows up at the precision of the text.
    var hasNotablePurgeable: Bool { purgeable >= 100_000_000 }
}
