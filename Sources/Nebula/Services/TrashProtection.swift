import Foundation

/// What the Lupa never offers to move to the Trash.
enum TrashProtection {
    /// Folders the system or this app depends on, contents included.
    private static let systemTrees = [
        "/system", "/usr", "/bin", "/sbin", "/private", "/etc", "/var", "/tmp", "/cores", "/opt/homebrew/bin",
        "/library/apple", "/library/application support/apple",
        "/library/launchdaemons", "/library/launchagents", "/library/keychains", "/library/nebula",
    ]
    /// Keys and settings inside a home folder, contents included.
    private static let homeTrees = [".ssh", ".gnupg", ".aws", ".config", ".kube", "library/keychains"]
    /// The standard home folders: their contents can go, they can't.
    private static let homeFolders: Set<String> = [
        "desktop", "documents", "downloads", "library", "movies", "music", "pictures", "public",
    ]
    private static let packageExtensions: Set<String> = [
        "app", "appex", "xpc", "framework", "bundle", "plugin", "kext", "component", "vst", "vst3", "prefpane",
        "qlgenerator", "mdimporter", "saver", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary",
        "fcpbundle", "logicx", "band", "sparsebundle", "xcodeproj", "xcworkspace", "xcarchive", "playground",
        "pkg", "mpkg", "rtfd", "pages", "numbers", "key",
    ]

    /// The reason to refuse, or nil when the item may be trashed. Pure: all
    /// it knows about the disk is what it's given. `insidePackage` covers
    /// packages only macOS recognises (see `isInsidePackage`).
    static func reason(path: String, home: String, appBundle: String, insidePackage: Bool = false) -> String? {
        // The disk ignores case by default, so ".SSH" is the same folder.
        let path = path.lowercased(), home = home.lowercased(), appBundle = appBundle.lowercased()
        func isOrInside(_ tree: String) -> Bool { path == tree || path.hasPrefix(tree + "/") }

        let parts = path.split(separator: "/").map(String.init)
        if parts.count <= 1 { return L("Pasta principal do disco") }
        if parts.count == 2 && parts[0] == "volumes" { return L("É um disco inteiro") }
        if systemTrees.contains(where: isOrInside) { return L("O macOS ou o Nebula precisam deste item") }
        if isOrInside(appBundle) || appBundle.hasPrefix(path + "/") { return L("O Nebula está aqui dentro") }

        // Applies to every user's home, not just this one's.
        var insideHome: String?
        if isOrInside(home) { insideHome = String(path.dropFirst(home.count + 1)) }
        else if parts[0] == "users" { insideHome = parts.dropFirst(2).joined(separator: "/") }
        if let inside = insideHome {
            if inside.isEmpty { return L("É a pasta pessoal de um usuário") }
            if homeFolders.contains(inside) { return L("Pasta padrão do macOS: dá para remover o que está dentro dela") }
            if homeTrees.contains(where: { inside == $0 || inside.hasPrefix($0 + "/") }) {
                return L("Guarda chaves, senhas ou configurações")
            }
            if inside == ".trash" || inside.hasPrefix(".trash/") { return L("Já está na Lixeira") }
        }
        if parts.contains(".trashes") { return L("Já está na Lixeira") }
        if path.hasSuffix(".keychain-db") || path.hasSuffix(".keychain") { return L("Guarda chaves, senhas ou configurações") }

        let inPackage = insidePackage || parts.dropLast().contains { packageExtensions.contains(($0 as NSString).pathExtension) }
        if inPackage { return L("Faz parte de um app ou pacote: remover só um pedaço estraga o resto") }
        return nil
    }

    /// Whether `folder` is, or is inside, something Finder shows as one file.
    static func isInsidePackage(_ folder: URL) -> Bool {
        var url = folder
        while url.path != "/" && !url.path.isEmpty {
            if (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
            url = url.deletingLastPathComponent()
        }
        return false
    }
}
