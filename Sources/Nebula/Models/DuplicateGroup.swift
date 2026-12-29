import Foundation

struct DuplicateFile: Identifiable, Hashable {
    /// Every path found for this same file; more than one means hard links.
    fileprivate(set) var paths: [URL]
    let stamp: FileStamp
    /// When it arrived in its folder. Finder copies keep the original's other
    /// dates, so this is what tells them apart.
    let added: Date?
    /// The one file in a group that stays. Never selected.
    fileprivate(set) var keep = false
    fileprivate(set) var selected = false

    init(paths: [URL], stamp: FileStamp, added: Date?) {
        self.paths = paths
        self.stamp = stamp
        self.added = added
    }

    var id: FileIdentity { stamp.identity }
    var url: URL { paths[0] }
    var size: Int64 { stamp.size }
    /// Another name for the same data exists: removing this one frees nothing.
    var isHardLinked: Bool { stamp.linkCount > 1 }
    var reclaimable: Int64 { isHardLinked ? 0 : size }

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.paths == b.paths && a.keep == b.keep && a.selected == b.selected
    }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

enum DuplicateKeepRule: String, CaseIterable, Identifiable {
    case oldest, newest
    var id: String { rawValue }
    var title: String { self == .oldest ? L("a mais antiga") : L("a mais nova") }

    func choose(from files: [DuplicateFile]) -> DuplicateFile.ID? {
        func isOlder(_ a: DuplicateFile, _ b: DuplicateFile) -> Bool {
            if a.stamp.modifiedNs != b.stamp.modifiedNs { return a.stamp.modifiedNs < b.stamp.modifiedNs }
            if let x = a.added, let y = b.added, x != y { return x < y }
            return a.url.path.count != b.url.path.count
                ? a.url.path.count < b.url.path.count
                : a.url.path < b.url.path
        }
        return (self == .oldest ? files.min(by: isOlder) : files.max(by: isOlder))?.id
    }
}

/// One file to remove and the copy that justifies removing it.
struct DuplicateRemoval {
    let file: DuplicateFile
    let keeper: DuplicateFile
    let hash: String
}

/// Files with the same content. Its methods are the only way to change what
/// is kept or selected, so exactly one file is always kept and unselected.
struct DuplicateGroup: Identifiable {
    /// SHA-256 of the content.
    let hash: String
    private(set) var files: [DuplicateFile]

    var id: String { hash }
    var size: Int64 { files.first?.size ?? 0 }

    /// nil when there is no duplicate to speak of.
    init?(hash: String, files: [DuplicateFile], rule: DuplicateKeepRule) {
        guard files.count > 1 else { return nil }
        self.hash = hash
        self.files = files
        apply(rule)
    }

    var removals: [DuplicateRemoval] {
        guard let keeper = files.first(where: \.keep) else { return [] }
        return files.filter { $0.selected && !$0.keep }.map { DuplicateRemoval(file: $0, keeper: keeper, hash: hash) }
    }

    mutating func toggle(_ id: DuplicateFile.ID) {
        guard let i = files.firstIndex(where: { $0.id == id }), !files[i].keep else { return }
        files[i].selected.toggle()
    }

    mutating func setCopiesSelected(_ selected: Bool) {
        for i in files.indices { files[i].selected = selected && !files[i].keep }
    }

    /// The new kept file trades places with the old one: if it was marked,
    /// the old one becomes marked, so the number of copies left stays what
    /// the user had chosen.
    mutating func keep(_ id: DuplicateFile.ID) {
        guard let new = files.firstIndex(where: { $0.id == id }), !files[new].keep else { return }
        if let old = files.firstIndex(where: \.keep) {
            files[old].keep = false
            files[old].selected = files[new].selected
        }
        files[new].keep = true
        files[new].selected = false
    }

    mutating func apply(_ rule: DuplicateKeepRule) {
        if let id = rule.choose(from: files) { keep(id) }
    }

    /// The group without the paths that fail `isIncluded`; nil when fewer
    /// than two files are left. If the kept file goes, `rule` picks another.
    func filteringPaths(rule: DuplicateKeepRule, _ isIncluded: (URL) -> Bool) -> DuplicateGroup? {
        var copy = self
        copy.files = files.compactMap { file in
            var file = file
            file.paths = file.paths.filter(isIncluded)
            return file.paths.isEmpty ? nil : file
        }
        guard copy.files.count > 1 else { return nil }
        if !copy.files.contains(where: \.keep) { copy.apply(rule) }
        return copy
    }
}
