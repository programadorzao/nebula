import Foundation

/// What the user decided about "Lixo do Sistema" and must outlive the app:
/// where the projects are and what is never to be removed. Plain paths are
/// enough because the app isn't sandboxed.
struct JunkPreferences {
    var defaults: UserDefaults = .standard
    var home: URL = FS.home

    private enum Key {
        static let folders = "junk.projectFolders"
        static let neverRemove = "junk.neverRemove"
    }

    /// Until the user touches the list, the two folders the app always searched.
    var projectFolders: [URL] {
        get {
            if let saved = defaults.stringArray(forKey: Key.folders) { return saved.map { URL(fileURLWithPath: $0) } }
            return homeFolders(named: ["developer", "projects"])
        }
        nonmutating set { defaults.set(newValue.map(JunkRules.key), forKey: Key.folders) }
    }

    /// Common project folders that exist here and aren't in the list yet.
    var suggestedFolders: [URL] {
        let current = Set(projectFolders.map(JunkRules.key))
        return homeFolders(named: ["developer", "projects", "projetos", "desktop", "documents", "code", "dev"])
            .filter { !current.contains(JunkRules.key(for: $0)) }
    }

    var neverRemove: Set<String> {
        get { Set(defaults.stringArray(forKey: Key.neverRemove) ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: Key.neverRemove) }
    }

    /// Goes through the real listing so the path keeps the spelling on disk
    /// ("Dev", not "dev"), which the duplicate check depends on.
    private func homeFolders(named names: Set<String>) -> [URL] {
        FS.children(of: home)
            .filter { names.contains($0.lastPathComponent.lowercased()) && FS.isDirectory($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
