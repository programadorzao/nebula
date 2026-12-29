import Foundation

/// Scans the well-known junk locations on disk, grouped into `JunkCategoryKind`s.
/// Read-only: it never deletes anything. Removal happens separately, after the
/// user reviews and (de)selects individual items.
actor JunkScanner {
    private let home: URL

    /// `home` is only ever something else in the checks.
    init(home: URL = FS.home) { self.home = home }

    /// Scans every category in turn. `onCategory` fires right before each one
    /// starts, so a caller can show real, step-by-step progress instead of a
    /// generic spinner — this is the actual scan order, not a simulated one.
    /// Throws `CancellationError` when the Task is cancelled: a half-measured
    /// list would show wrong sizes.
    func scan(projectRoots: [URL], onCategory: (@MainActor (JunkCategoryKind, Int, Int) -> Void)? = nil) async throws -> [JunkCategoryResult] {
        var results: [JunkCategoryResult] = []
        let kinds = JunkCategoryKind.allCases
        for (index, kind) in kinds.enumerated() {
            try Task.checkCancellation()
            await onCategory?(kind, index + 1, kinds.count)
            results.append(JunkCategoryResult(kind: kind, items: try items(of: kind, projectRoots: projectRoots)))
        }
        return JunkRules.deduplicated(results)
    }

    private func items(of kind: JunkCategoryKind, projectRoots: [URL]) throws -> [JunkItem] {
        switch kind {
        case .userCaches, .aiTools:
            return try measure(cacheFolders(for: kind), kind)
        case .devCaches:
            return try measure(cacheFolders(for: kind) + [inHome(".npm"), inHome(".gradle/caches"), inHome(".cargo/registry/cache")], kind)
        case .xcode:
            return try measure([
                inHome("Library/Developer/Xcode/DerivedData"),
                inHome("Library/Developer/Xcode/iOS DeviceSupport"),
                inHome("Library/Developer/Xcode/watchOS DeviceSupport"),
                inHome("Library/Developer/CoreSimulator/Caches"),
            ], kind)
        case .userLogs:
            return try measure(FS.children(of: inHome("Library/Logs")), kind)
        case .deviceBackups:
            return try measure(FS.children(of: inHome("Library/Application Support/MobileSync/Backup")), kind)
        case .incompleteDownloads:
            return try measure(downloads(withSuffixes: [".download", ".crdownload", ".part"]), kind)
        case .installers:
            return try measure(downloads(withSuffixes: [".dmg", ".pkg"]), kind)
        case .projectArtifacts:
            return try measure(projectArtifacts(under: projectRoots), kind) { url in
                "\(url.deletingLastPathComponent().lastPathComponent) · \(url.lastPathComponent)"
            }
        case .dotCache:
            return try measure([inHome(".cache")], kind)
        }
    }

    // MARK: - Where to look

    private func inHome(_ subpath: String) -> URL {
        home.appendingPathComponent(subpath, isDirectory: true)
    }

    private func cacheFolders(for kind: JunkCategoryKind) -> [URL] {
        FS.children(of: inHome("Library/Caches"))
            .filter { JunkRules.cacheCategory(forFolder: $0.lastPathComponent) == kind }
    }

    private func downloads(withSuffixes suffixes: [String]) -> [URL] {
        FS.children(of: inHome("Downloads"))
            .filter { url in suffixes.contains { url.lastPathComponent.lowercased().hasSuffix($0) } }
    }

    private func projectArtifacts(under roots: [URL]) -> [URL] {
        let library = JunkRules.key(for: inHome("Library"))
        return FS.findDirectories(
            under: roots,
            match: { JunkRules.isProjectArtifact($0.lastPathComponent, siblings: $1) },
            enter: { url in
                let name = url.lastPathComponent
                return JunkRules.shouldSearch(name) && !(name == "Library" && JunkRules.key(for: url) == library)
            }
        )
    }

    // MARK: - Measuring

    private func measure(_ urls: [URL], _ kind: JunkCategoryKind, title: (URL) -> String? = { _ in nil }) throws -> [JunkItem] {
        var items: [JunkItem] = []
        for url in urls where !isLink(url) && FS.exists(url) {
            let size = FS.allocatedSize(of: url)
            // Checked after measuring: a cancelled measurement stops halfway.
            try Task.checkCancellation()
            guard size > 0 else { continue }
            items.append(JunkItem(url: url, size: size, selected: kind.selectedByDefault, title: title(url)))
        }
        return items
    }

    /// Removing a link frees nothing, whatever the size of its target.
    private func isLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }
}
