import Foundation

struct LensNode: Identifiable, Hashable {
    var id: String { (title ?? "") + url.path }
    let url: URL
    /// -1 while it's still being measured.
    var size: Int64
    let isDirectory: Bool
    /// Overrides the file name — used for the synthetic "Sistema e outros"
    /// entry, which isn't a real folder.
    var title: String? = nil
    /// Why this item can't go to the Trash; nil when it can. Decided once,
    /// when the folder is listed (see `TrashProtection`).
    var protection: String? = nil
    var isMeasured: Bool { size >= 0 }
    var canTrash: Bool { title == nil && protection == nil }
    var name: String { title ?? (url.path == "/" ? "Macintosh HD" : url.lastPathComponent) }
}
