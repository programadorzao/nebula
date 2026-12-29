import Foundation

/// A tick (or untick) the user made by hand on one path.
struct JunkChoice: Equatable {
    var selected: Bool
    /// The row already said "app aberto" when it was ticked, so a later
    /// refresh must not undo it.
    var appWasOpen = false
}

/// Everything that decides how the raw scan is presented and what gets removed.
struct JunkScanContext {
    var neverRemove: Set<String> = []
    var choices: [String: JunkChoice] = [:]
    var runningBundleIDs: Set<String> = []
}

/// The decisions behind "Lixo do Sistema", kept free of disk scanning and UI
/// so `Nebula --check junk` can prove them.
enum JunkRules {

    // MARK: Paths

    /// One spelling per file: standardized, with the parent's symlinks
    /// resolved. The last component is left alone, since removing a link
    /// removes the link and not what it points to.
    static func key(for url: URL) -> String {
        let standard = url.standardizedFileURL
        guard standard.path != "/" else { return "/" }
        let parent = standard.deletingLastPathComponent().resolvingSymlinksInPath().path
        return (parent == "/" ? "" : parent) + "/" + standard.lastPathComponent
    }

    static func isInside(_ key: String, _ folder: String) -> Bool {
        folder == "/" ? key != "/" : key.hasPrefix(folder + "/")
    }

    // MARK: Project folders

    /// A build folder is only junk when the file that recreates it sits
    /// beside it; "build" or "dist" alone may be someone's real work.
    static let projectMarkers: [String: Set<String>] = [
        "node_modules": ["package.json"],
        "dist": ["package.json"],
        ".next": ["package.json"],
        ".turbo": ["package.json", "turbo.json"],
        ".build": ["Package.swift"],
        "target": ["Cargo.toml", "pom.xml"],
        "build": ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "pubspec.yaml"],
    ]

    static func isProjectArtifact(_ name: String, siblings: Set<String>) -> Bool {
        guard let markers = projectMarkers[name] else { return false }
        return !markers.isDisjoint(with: siblings)
    }

    /// Folders of installed dependencies: each package inside may carry its
    /// own package.json + dist, and removing that would break the project.
    private static let dependencyFolders: Set<String> = ["node_modules", "bower_components", "vendor", "Pods", "Carthage", "site-packages"]

    /// Hidden folders stay closed too: ~/.vscode/extensions and friends keep
    /// installed tools that look just like projects.
    static func shouldSearch(_ name: String) -> Bool {
        !name.hasPrefix(".") && !dependencyFolders.contains(name)
    }

    /// Why `folder` can't be a project folder, or nil when it can.
    static func refusal(forProjectFolder folder: URL, home: URL) -> String? {
        let path = key(for: folder)
        let system = ["/System", "/Library", "/Applications", "/usr", "/opt", "/bin", "/sbin", key(for: home) + "/Library"]
        if ["/", "/Users", "/Volumes"].contains(path) || system.contains(where: { path == $0 || isInside(path, $0) }) {
            return L("Escolha uma pasta sua, com projetos. \"\(folder.path)\" é do sistema ou ampla demais.")
        }
        return nil
    }

    // MARK: Caches

    /// Every folder of ~/Library/Caches goes to exactly one category. Whole
    /// words only: "bun" must not catch "com.x.bundler".
    static func cacheCategory(forFolder name: String) -> JunkCategoryKind {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if words.contains(where: { ["npm", "pnpm", "yarn", "bun", "cocoapods", "gradle", "cargo", "pip"].contains($0) }) { return .devCaches }
        let ai = ["claude", "cursor", "copilot", "anthropic", "openai"]
        if words.contains(where: { word in ai.contains { word.hasPrefix($0) } }) { return .aiTools }
        return .userCaches
    }

    /// ".ShipIt" is where Squirrel-based apps keep a downloaded update.
    static func isCacheOfRunningApp(_ folderName: String, runningBundleIDs: Set<String>) -> Bool {
        let suffix = ".ShipIt"
        return runningBundleIDs.contains(folderName)
            || (folderName.hasSuffix(suffix) && runningBundleIDs.contains(String(folderName.dropLast(suffix.count))))
    }

    // MARK: Selection

    /// One path, one category: the first category to list it keeps it.
    static func deduplicated(_ categories: [JunkCategoryResult]) -> [JunkCategoryResult] {
        var seen: Set<String> = []
        return categories.map { category in
            var category = category
            category.items = category.items.filter { seen.insert($0.key).inserted }
            return category
        }
    }

    /// Also true for a folder that contains a protected path, since removing
    /// it would take the protected one along.
    static func isProtected(_ key: String, by neverRemove: Set<String>) -> Bool {
        neverRemove.contains { key == $0 || isInside(key, $0) || isInside($0, key) }
    }

    /// Works out note and selection of every item from scratch, so it can run
    /// again whenever the context changes.
    static func apply(_ context: JunkScanContext, to categories: [JunkCategoryResult]) -> [JunkCategoryResult] {
        categories.map { category in
            var category = category
            for i in category.items.indices {
                let item = category.items[i]
                let choice = context.choices[item.key]
                let protected = isProtected(item.key, by: context.neverRemove)
                let open = category.kind.holdsAppCaches
                    && isCacheOfRunningApp(item.url.lastPathComponent, runningBundleIDs: context.runningBundleIDs)
                category.items[i].neverRemove = protected
                category.items[i].appIsOpen = open
                category.items[i].selected = !protected
                    && (choice?.selected ?? (category.kind.selectedByDefault && !open))
                    && !(open && choice?.appWasOpen != true)
            }
            return category
        }
    }

    /// Drops items that sit inside another one of the list: they go with it,
    /// so they count (and are removed) only once.
    static func outermost(_ items: [JunkItem]) -> [JunkItem] {
        let keys = Set(items.map(\.key))
        var seen: Set<String> = []
        return items.filter { item in
            guard seen.insert(item.key).inserted else { return false }
            var parent = (item.key as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if keys.contains(parent) { return false }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return true
        }
    }

    static func itemsToRemove(_ categories: [JunkCategoryResult]) -> [JunkItem] {
        outermost(categories.flatMap(\.items).filter { $0.selected && !$0.neverRemove })
    }

    /// `selected` is what is ticked; `others` is what was also found and waits
    /// for the user to choose.
    static func totals(_ categories: [JunkCategoryResult]) -> (selected: Int64, others: Int64) {
        let selected = itemsToRemove(categories).reduce(0) { $0 + $1.size }
        let all = outermost(categories.flatMap(\.visibleItems)).reduce(0) { $0 + $1.size }
        return (selected, max(0, all - selected))
    }

    // MARK: Result text

    static func summary(of result: BulkRemovalResult, bytes: Int64, permanently: Bool) -> (title: String, message: String) {
        let count = result.succeeded.count
        let size = ByteFormat.string(bytes)
        var lines: [String] = []
        if count == 0 {
            lines.append(L("Nada foi removido."))
        } else if permanently {
            lines.append(count == 1 ? L("1 item apagado (\(size)).") : L("\(count) itens apagados (\(size))."))
        } else {
            lines.append(count == 1 ? L("1 item foi para a Lixeira (\(size)).") : L("\(count) itens foram para a Lixeira (\(size))."))
            lines.append(L("O espaço só volta quando você esvaziar a Lixeira."))
        }
        if result.cancelled { lines.append(L("Você cancelou: o resto ficou onde estava.")) }
        if result.hasFailures {
            lines.append(result.failures.count == 1 ? L("1 item não pôde ser removido:") : L("\(result.failures.count) itens não puderam ser removidos:"))
            lines += result.failures.prefix(3).map { "• \($0.url.lastPathComponent): \($0.error.localizedDescription)" }
        }
        let title = result.cancelled ? L("Limpeza cancelada") : result.hasFailures ? L("Limpeza parcial") : L("Limpeza concluída")
        return (title, lines.joined(separator: "\n"))
    }
}
