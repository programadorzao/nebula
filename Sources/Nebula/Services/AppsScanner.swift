import Foundation
import AppKit

/// Lists installed applications and, for a chosen one, the caches/preferences/
/// logs/state it left spread around the home Library. Read-only; what belongs
/// to the app is decided by `UninstallMatcher`.
actor AppsScanner {

    func scanApplications() async -> [InstalledApp] {
        Self.applicationURLs(in: Self.userVisibleFolders).map { url in
            let alias = Self.aliasTarget(of: url)
            let bundle = AppBundleInfo(at: alias ?? url)
            return InstalledApp(
                name: url.deletingPathExtension().lastPathComponent,
                bundleIdentifier: bundle.identifier,
                url: url,
                size: alias == nil ? Self.fullSize(of: url) : 0,
                names: bundle.names,
                aliasTarget: alias,
                protection: Self.protection(identifier: bundle.identifier, url: url, aliasTarget: alias)
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func protection(identifier: String?, url: URL, aliasTarget: URL?) -> AppProtection? {
        let id = identifier?.lowercased() ?? ""
        if id.hasPrefix("com.apple.") { return .apple }
        if id == "local.nebula" || samePlace(url, Bundle.main.bundleURL) { return .nebula }
        if let aliasTarget { return .alias(aliasTarget) }
        return id.isEmpty ? .unknownIdentifier : nil
    }

    // MARK: - Leftovers

    func scanLeftovers(for app: InstalledApp) async -> [AppLeftover] {
        guard let bundleID = app.bundleIdentifier, app.protection == nil else { return [] }
        let target = UninstallMatcher.Target(
            names: app.names,
            bundleID: bundleID,
            embeddedIDs: AppBundleInfo.embeddedIdentifiers(in: app.url)
        )
        var others = Self.otherApps(than: app)

        var found: [AppLeftover] = []
        var seen: Set<String> = []
        for (root, folder) in Self.searchRoots {
            for child in (try? FS.fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                if Task.isCancelled { return [] }
                let name = child.lastPathComponent
                var match = UninstallMatcher.match(name, in: folder, target: target, others: others)
                if match == .certain {
                    // Apps kept outside the usual folders don't show up in
                    // `others`; macOS knows about them.
                    let owned = UninstallMatcher.longerIdentifiers(in: name, folder: folder, target: target)
                        .filter { Self.isInstalled($0, outside: app.url) }
                    if !owned.isEmpty {
                        others.ids.formUnion(owned)
                        match = UninstallMatcher.match(name, in: folder, target: target, others: others)
                    }
                }
                // An agent that runs something inside the app is the app's,
                // whatever its file is called.
                if match != .certain, root.lastPathComponent == "LaunchAgents",
                   let program = LaunchAgentControl.PlistInfo(at: child).program,
                   Self.isInside(program, app.url) {
                    match = .certain
                }
                guard match != .none, seen.insert(child.path.lowercased()).inserted else { continue }
                found.append(AppLeftover(url: child, size: Self.fullSize(of: child), certain: match == .certain))
            }
        }

        // A link in /Applications to this app would point to nothing.
        for url in Self.applicationURLs(in: Self.userVisibleFolders) {
            if let alias = Self.aliasTarget(of: url), Self.samePlace(alias, app.url) {
                found.append(AppLeftover(url: url, size: 0, certain: true))
            }
        }
        return Task.isCancelled ? [] : found
    }

    private static var searchRoots: [(URL, UninstallMatcher.Folder)] {
        [
            (FS.library("Caches"), .regular),
            (FS.library("Preferences"), .regular),
            (FS.library("Preferences/ByHost"), .regular),
            (FS.library("Application Support"), .regular),
            (FS.library("Logs"), .regular),
            (FS.library("Saved Application State"), .regular),
            (FS.library("HTTPStorages"), .regular),
            (FS.library("WebKit"), .regular),
            (FS.library("Cookies"), .regular),
            (FS.library("Containers"), .regular),
            (FS.library("Group Containers"), .grouped),
            (FS.library("Application Scripts"), .grouped),
            (FS.library("LaunchAgents"), .regular),
        ]
    }

    /// Folders macOS didn't let the app read (no Full Disk Access), so
    /// "nothing found" isn't taken as "nothing there".
    nonisolated func unreadableFolders() -> [String] {
        Self.searchRoots.map(\.0).filter { root in
            do { _ = try FS.fm.contentsOfDirectory(atPath: root.path); return false }
            catch CocoaError.fileReadNoSuchFile { return false }
            catch { return true }
        }.map(\.lastPathComponent)
    }

    /// True when an app with this identifier is still installed in one of
    /// the usual folders.
    func isStillInstalled(_ identifier: String) -> Bool {
        Self.installedBundles().contains { AppBundleInfo(at: $0).identifier?.lowercased() == identifier.lowercased() }
    }

    /// Stops agents whose plist has just gone to the Trash; otherwise they
    /// would keep running until the next login.
    func unloadAgents(labels: [String]) {
        let control = LaunchAgentControl()
        for label in labels { control.unload(label) }
    }

    // MARK: - Installed apps

    private static var userVisibleFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"), FS.home.appendingPathComponent("Applications")]
    }

    /// Apps in these folders and one folder below ("/Applications/OpenVPN
    /// Connect/…", "~/Applications/Chrome Apps.localized/…").
    static func applicationURLs(in folders: [URL]) -> [URL] {
        folders.flatMap { root in
            FS.children(of: root).flatMap { item -> [URL] in
                if item.pathExtension.lowercased() == "app" { return [item] }
                guard FS.isDirectory(item), aliasTarget(of: item) == nil else { return [] }
                return FS.children(of: item).filter { $0.pathExtension.lowercased() == "app" }
            }
        }
    }

    /// Where a symlink or Finder alias leads; nil for the real thing.
    static func aliasTarget(of url: URL) -> URL? {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey])
        if values?.isSymbolicLink == true { return url.resolvingSymlinksInPath() }
        guard values?.isAliasFile == true else { return nil }
        return try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
    }

    /// Every real app bundle, links resolved and repeated ones dropped.
    private static func installedBundles() -> [URL] {
        var seen: Set<String> = []
        return applicationURLs(in: userVisibleFolders + [URL(fileURLWithPath: "/System/Applications")])
            .map { aliasTarget(of: $0) ?? $0 }
            .filter { FS.exists($0) && seen.insert(canonical($0)).inserted }
    }

    private static func otherApps(than app: InstalledApp) -> UninstallMatcher.Others {
        var ids: [String] = [], names: [String] = []
        for url in installedBundles() where !samePlace(url, app.url) {
            let info = AppBundleInfo(at: url)
            if let id = info.identifier { ids.append(id) }
            names += info.names
            ids += AppBundleInfo.embeddedIdentifiers(in: url, includingFrameworks: true)
        }
        return .init(ids: ids, names: names)
    }

    private static func isInstalled(_ identifier: String, outside app: URL) -> Bool {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).contains {
            FS.exists($0) && !isInside($0.path, app) && !$0.path.contains("/.Trash/")
        }
    }

    // MARK: - Paths and sizes

    private static func canonical(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
    }

    static func samePlace(_ a: URL, _ b: URL) -> Bool { canonical(a) == canonical(b) }

    static func isInside(_ path: String, _ folder: URL) -> Bool {
        let inner = canonical(URL(fileURLWithPath: path)), outer = canonical(folder)
        return inner == outer || inner.hasPrefix(outer + "/")
    }

    /// Like `FS.allocatedSize`, but counting hidden files too.
    static func fullSize(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey]
        guard let own = try? url.resourceValues(forKeys: keys) else { return 0 }
        guard own.isDirectory == true else { return Int64(own.totalFileAllocatedSize ?? 0) }
        guard let files = FS.fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            if Task.isCancelled { break }
            if let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true {
                total += Int64(values.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }
}

/// What the Info.plist of an app says. Read straight from disk because
/// `Bundle` keeps the first version it saw, even after the app is replaced.
struct AppBundleInfo {
    let identifier: String?
    let names: [String]

    init(at url: URL) {
        // iPad apps keep the real bundle behind the "WrappedBundle" link.
        let info = ["Contents/Info.plist", "WrappedBundle/Info.plist"].lazy
            .compactMap { NSDictionary(contentsOf: url.appendingPathComponent($0)) }.first
        let id = info?["CFBundleIdentifier"] as? String
        identifier = id?.isEmpty == false ? id : nil
        let all = [url.deletingPathExtension().lastPathComponent, info?["CFBundleName"] as? String, info?["CFBundleDisplayName"] as? String]
        names = Array(Set(all.compactMap { $0 }.filter { !$0.isEmpty })).sorted()
    }

    /// Identifiers of the helpers and extensions inside an app. Frameworks
    /// are third-party code, so they only count when protecting other apps.
    static func embeddedIdentifiers(in app: URL, includingFrameworks: Bool = false, depth: Int = 0) -> [String] {
        let contents = app.appendingPathComponent("Contents")
        var folders = ["PlugIns", "Extensions", "XPCServices", "Helpers", "MacOS", "Library/LoginItems", "Library/SystemExtensions"]
            .map { contents.appendingPathComponent($0) }
        if includingFrameworks {
            let frameworks = contents.appendingPathComponent("Frameworks")
            folders.append(frameworks)
            for framework in FS.children(of: frameworks) where framework.pathExtension == "framework" {
                folders += ["Helpers", "XPCServices", "Versions/Current", "Versions/Current/Helpers", "Versions/Current/XPCServices"]
                    .map { framework.appendingPathComponent($0) }
            }
        }
        return folders.flatMap { FS.children(of: $0) }
            .filter { ["app", "appex", "xpc", "systemextension"].contains($0.pathExtension) }
            .flatMap { bundle -> [String] in
                let nested = depth < 2 ? embeddedIdentifiers(in: bundle, includingFrameworks: includingFrameworks, depth: depth + 1) : []
                return [AppBundleInfo(at: bundle).identifier].compactMap { $0 } + nested
            }
    }
}
