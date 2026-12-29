import Foundation

struct DiskVolume: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let space: DiskSpace
    let isRemovable: Bool
    let isInternal: Bool
    /// External disks, sticks and disk images; never the startup disk.
    let canEject: Bool

    var totalCapacity: Int64 { space.total }
    /// Includes what macOS clears by itself when needed (see `DiskSpace`).
    var availableCapacity: Int64 { space.free }
    var usedCapacity: Int64 { space.used }

    /// "155 GB livres de 494 GB, sendo 53 GB que o macOS libera quando precisar"
    /// Goes under the free space, which the screen shows in large type.
    var detailText: String {
        let text = L("de \(ByteFormat.string(space.total))")
        return space.hasNotablePurgeable ? text + L(", sendo \(ByteFormat.string(space.purgeable)) que o macOS libera quando precisar") : text
    }

    static func == (a: DiskVolume, b: DiskVolume) -> Bool {
        a.url == b.url && a.name == b.name && a.space == b.space
    }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }
}
