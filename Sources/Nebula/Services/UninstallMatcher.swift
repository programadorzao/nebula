import Foundation

/// Decides whether a file in the user's Library belongs to an app. Pure: no
/// disk access, so the rules are tested with real names in `UninstallChecks`.
///
/// Missing a leftover is fine; taking another app's file is not. So the name
/// must BE the identifier (or the identifier followed by "." or "-"), never
/// just contain it, and an identifier of another installed app always wins.
enum UninstallMatcher {
    enum Match: Equatable {
        /// Named after the app's identifier: comes marked.
        case certain
        /// Same name as the app, or a loose identifier: shown, not marked.
        case maybe
        case none
    }

    enum Folder {
        case regular
        /// Group Containers and Application Scripts, where names may start
        /// with "group." and/or a team prefix ("UBF8T346G9.").
        case grouped
    }

    struct Target {
        var names: [String]
        var bundleID: String
        /// Helpers and extensions shipped inside the app.
        var embeddedIDs: [String] = []
    }

    /// Everything else installed on this Mac.
    struct Others {
        var ids: Set<String> = []
        var names: Set<String> = []

        init(ids: [String] = [], names: [String] = []) {
            self.ids = Set(ids.map { $0.lowercased() })
            self.names = Set(names.map { $0.lowercased() })
        }
    }

    static func match(_ fileName: String, in folder: Folder, target: Target, others: Others) -> Match {
        let candidates = folder == .grouped ? withoutGroupPrefixes(fileName) : [fileName.lowercased()]
        let ownIDs = ([target.bundleID] + target.embeddedIDs)
            .map { $0.lowercased() }
            .filter { !$0.isEmpty && ($0 == target.bundleID.lowercased() || !$0.hasPrefix("com.apple.")) }

        var best: (id: String, rest: String)?
        var otherLength = 0
        for name in candidates {
            for id in ownIDs {
                if let rest = remainder(of: name, after: id), id.count > (best?.id.count ?? 0) { best = (id, rest) }
            }
            for id in others.ids where id.count > otherLength && remainder(of: name, after: id) != nil {
                otherLength = id.count
            }
        }

        // The most specific identifier owns the file. A tie means the same
        // identifier is also in another app, which still needs the file.
        if otherLength > 0, otherLength >= (best?.id.count ?? 0) { return .none }

        if let best {
            if isShared(best.id) { return .maybe }
            let plain = best.rest.isEmpty || knownEndings.contains(best.rest)
            switch best.id.split(separator: ".").count {
            case 3...: return .certain
            // "com.vendor" could be the vendor's prefix rather than one app's.
            case 2: return plain ? .certain : .maybe
            default: return plain ? .maybe : .none
            }
        }

        let base = withoutKnownEnding(fileName.lowercased())
        guard target.names.contains(where: { $0.lowercased() == base }),
              !others.names.contains(base), !vendorFolders.contains(base) else { return .none }
        return .maybe
    }

    /// Identifiers longer than the app's own that this file could be named
    /// after ("com.x.App.beta.plist" → "com.x.App.beta"), for the caller to
    /// ask macOS whether an app with that identifier exists somewhere else.
    static func longerIdentifiers(in fileName: String, folder: Folder, target: Target) -> [String] {
        let ids = ([target.bundleID] + target.embeddedIDs).map { $0.lowercased() }
        var found: Set<String> = []
        for name in folder == .grouped ? withoutGroupPrefixes(fileName) : [fileName.lowercased()] {
            let base = withoutKnownEnding(name)
            for id in ids {
                guard let rest = remainder(of: base, after: id), !rest.isEmpty else { continue }
                for i in rest.indices.dropFirst() where rest[i] == "." || rest[i] == "-" { found.insert(id + rest[..<i]) }
                found.insert(base)
            }
        }
        return found.subtracting(ids).sorted()
    }

    /// What follows `id` in `name`, or nil when `name` isn't `id` itself or
    /// `id` followed by "." or "-". Both lowercased: the disk ignores case.
    private static func remainder(of name: String, after id: String) -> String? {
        guard name.hasPrefix(id) else { return nil }
        let rest = String(name.dropFirst(id.count))
        return rest.isEmpty || rest.hasPrefix(".") || rest.hasPrefix("-") ? rest : nil
    }

    /// The name itself plus what is left after "group." and/or a team prefix.
    private static func withoutGroupPrefixes(_ fileName: String) -> [String] {
        var names = [fileName]
        var rest = Substring(fileName)
        for _ in 0..<2 {
            if rest.lowercased().hasPrefix("group.") {
                rest = rest.dropFirst("group.".count)
            } else if let dot = rest.firstIndex(of: "."), rest[..<dot].count == 10,
                      rest[..<dot].allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) {
                rest = rest[rest.index(after: dot)...]
            } else { break }
            names.append(String(rest))
        }
        return names.map { $0.lowercased() }
    }

    private static func withoutKnownEnding(_ name: String) -> String {
        guard let ending = knownEndings.first(where: { name.hasSuffix($0) }) else { return name }
        return String(name.dropLast(ending.count))
    }

    private static let knownEndings: Set<String> = [".plist", ".savedstate", ".binarycookies", ".shipit"]

    /// Shipped inside many apps, or used by apps that never changed the
    /// default: having it inside this app doesn't make the files its own.
    private static func isShared(_ id: String) -> Bool {
        ["org.sparkle-project.", "com.google.googleupdater", "com.google.keystone", "com.microsoft.autoupdate",
         "com.github.electron", "org.chromium.", "org.jcef."].contains { id.hasPrefix($0) }
    }

    /// Folders named after a company or a system function, shared by apps.
    private static let vendorFolders: Set<String> = [
        "apple", "google", "microsoft", "adobe", "jetbrains", "mozilla", "openai", "anthropic",
        "caches", "logs", "preferences", "cloudkit", "byhost", "temporaryitems",
    ]
}
