import AppKit

/// Something worth waiting for in "Acordado até terminar".
struct WaitCandidate: Identifiable, Equatable {
    let process: WatchedProcess
    /// The file, site or scheme it works on, when that is safe to show.
    var detail: String?
    /// The folder it runs in, with "~" for the home.
    var folder: String?

    var id: WatchedProcess { process }

    func matches(_ search: String) -> Bool {
        let words = search.split(separator: " ")
        let text = [process.name, detail, folder].compactMap { $0 }.joined(separator: " ")
        return words.allSatisfy { text.localizedStandardContains($0) }
    }

    /// "filme.mov · em ~/Movies · há 12 min"
    func description(at now: Date) -> String {
        [detail, folder.map { L("em \($0)") }, L("há \(WatchedProcess.durationText(now.timeIntervalSince(process.startedAt)))")]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// Picks the commands worth waiting for and says what each one is.
///
/// A command line can carry passwords, so it is never shown as it is. Only
/// pieces known to be harmless are picked out (a subcommand, a file name, a
/// site's name), and none at all when any argument looks like a secret.
enum WaitCandidates {
    // MARK: - Which ones

    static func commands(from all: [RunningProcess], home: String = NSHomeDirectory()) -> [WaitCandidate] {
        let byPID = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        return all.filter { isWork($0) && !isStep($0, byPID) }
            .sorted { $0.startedAt > $1.startedAt }
            .map { process in
                let (name, detail) = describe(process)
                return WaitCandidate(
                    process: WatchedProcess(pid: process.pid, startedAt: process.startedAt, name: name, isApp: false),
                    detail: detail, folder: shortFolder(process.folder, home: home)
                )
            }
    }

    private static let interpreters: Set = ["node", "deno", "bun", "python", "ruby", "perl", "php", "java"]
    private static let shells: Set = ["sh", "bash", "zsh", "fish"]
    /// Tools whose own children are only steps of the same work.
    private static let runners: Set = ["swift", "xcodebuild", "npm", "npx", "pnpm", "yarn", "bun", "brew", "make", "ninja", "cmake",
                                       "cargo", "go", "git", "docker", "gradle", "mvn", "pip", "fastlane", "flutter"]
    private static let tools: Set = runners.union([
        "swiftc", "rustc", "clang", "tsc", "ffmpeg", "HandBrakeCLI", "rsync", "scp", "sftp", "curl", "wget", "aria2c", "yt-dlp",
        "tar", "zip", "unzip", "ditto", "cp", "mv", "dd", "hdiutil", "gzip", "xz", "zstd", "7z", "uv", "terraform", "dart",
    ])
    /// With these, the first word says what is being done.
    private static let withSubcommand: Set = ["swift", "npm", "pnpm", "yarn", "bun", "brew", "make", "cargo", "go", "git", "docker",
                                              "gradle", "mvn", "pip", "fastlane", "flutter", "dart", "uv", "terraform", "hdiutil"]
    private static let dockerWork: Set = ["build", "buildx", "compose", "pull", "push", "run", "save", "load", "cp"]

    private static let helpers = ["/extensions/", "/Contents/Resources/app", "GradleDaemon", "KotlinCompileDaemon", "fsmonitor--daemon",
                                  "language-server", "languageserver", "tsserver"]

    static func isWork(_ process: RunningProcess) -> Bool {
        let tool = tool(process)
        // Helpers that editors keep running for as long as they are open.
        if ([process.path] + process.arguments).contains(where: { text in helpers.contains(where: text.contains) }) { return false }
        if tool == "docker" { return process.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }).map(dockerWork.contains) ?? false }
        if tools.contains(tool) { return true }
        // An interpreter or shell with nothing to run is someone's prompt.
        if interpreters.contains(tool) || shells.contains(tool) { return script(process) != nil }
        return false
    }

    private static func isStep(_ process: RunningProcess, _ byPID: [pid_t: RunningProcess]) -> Bool {
        var parent = byPID[process.parent]
        var hops = 0
        while let current = parent, hops < 20 {
            if runners.contains(tool(current)) && isWork(current) { return true }
            parent = current.parent == current.pid ? nil : byPID[current.parent]
            hops += 1
        }
        return false
    }

    // MARK: - What each one is

    /// The program's everyday name: "python3.13" is python, "swift-build" is
    /// swift, and npm and brew are scripts run by something else.
    static func tool(_ process: RunningProcess) -> String {
        let file = lastPart(process.path.isEmpty ? process.arguments.first ?? "" : process.path)
        if file.hasPrefix("swift-") && ["swift-build", "swift-test", "swift-run", "swift-package"].contains(file) { return "swift" }
        if file.lowercased().hasPrefix("python") { return wrapped(process) ?? "python" }
        if file == "docker-compose" { return "docker" }
        if ["node", "bash", "ruby", "java", "sh"].contains(file) { return wrapped(process) ?? file }
        return file
    }

    /// The tool a script or a changed title stands for.
    private static func wrapped(_ process: RunningProcess) -> String? {
        // npm writes "npm run build" over its own arguments.
        if let title = process.arguments.first?.split(separator: " ").first.map(String.init), ["npm", "npx", "pnpm", "yarn"].contains(title) { return title }
        guard let script = scriptPath(process) else { return nil }
        if isGradle(script) { return "gradle" }
        if script.contains("plexus.classworlds") { return "mvn" }
        let name = lastPart(script)
        for ending in ["", ".js", ".cjs", ".mjs", ".sh", ".rb", "-cli.js", "-cli.cjs"] where name.hasSuffix(ending) {
            let base = String(name.dropLast(ending.count))
            if tools.contains(base) { return base }
        }
        return nil
    }

    private static func isGradle(_ text: String) -> Bool {
        text.contains("GradleWrapperMain") || text.hasSuffix("gradle-wrapper.jar")
    }

    static func describe(_ process: RunningProcess) -> (name: String, detail: String?) {
        let tool = tool(process)
        // For Python, "-u" and "-h" have nothing to do with users or headers.
        let isInterpreter = interpreters.contains(tool)
        guard !hasSecret(process.arguments, userFlags: !isInterpreter) else { return (tool, nil) }

        if withSubcommand.contains(tool) {
            return ([tool, subcommand(process, tool)].compactMap { $0 }.joined(separator: " "), nil)
        }
        if isInterpreter || shells.contains(tool) {
            return ([tool, script(process)].compactMap { $0 }.joined(separator: " "), nil)
        }
        switch tool {
        case "ffmpeg", "HandBrakeCLI": return (tool, value(after: "-i", in: process.arguments).flatMap(safeFile))
        case "xcodebuild": return (tool, value(after: "-scheme", in: process.arguments).flatMap(safeWord))
        case "curl", "wget", "aria2c", "yt-dlp":
            return (tool, process.arguments.dropFirst().lazy.compactMap(site).first)
        default: return (tool, nil)
        }
    }

    private static func subcommand(_ process: RunningProcess, _ tool: String) -> String? {
        // One file does the work of swift-build, swift-test and others; only
        // the name it was called by tells which.
        let file = lastPart(process.arguments.first ?? "")
        if tool == "swift", file.hasPrefix("swift-") { return String(file.dropFirst("swift-".count)) }
        // What comes right after the tool's own name; anything after a flag
        // could be that flag's value.
        let words = process.arguments.flatMap { $0.split(separator: " ").map(String.init) }
        // Gradle's file shows up twice, first inside "-cp".
        let at = tool == "gradle" ? words.lastIndex { isGradle($0) || lastPart($0) == tool } : words.firstIndex { word in
            let name = lastPart(word)
            return name == tool || name.hasPrefix("\(tool).") || name.hasPrefix("\(tool)-cli.")
        }
        guard let at else { return nil }
        let rest = Array(words[(at + 1)...])
        guard let first = rest.first.flatMap(safeWord) else { return nil }
        guard first == "run", rest.count > 1, let second = safeWord(rest[1]) else { return first }
        return "run \(second)"
    }

    /// Only the file's name: "script.py", "servidor.jar" or a Python module.
    private static func script(_ process: RunningProcess) -> String? {
        scriptPath(process).map(lastPart).flatMap(safeFile)
    }

    /// Flags that carry code instead of a file, and flags followed by a value
    /// that isn't the file. The same letter means other things elsewhere.
    private static func flags(of process: RunningProcess) -> (code: Set<String>, withValue: Set<String>) {
        let file = lastPart(process.path.isEmpty ? process.arguments.first ?? "" : process.path).lowercased()
        if shells.contains(file) { return (["-c", "-lc", "-ic", "-lic", "-ec", "-ilc"], ["-o"]) }
        if file.hasPrefix("python") { return (["-c"], ["-W", "-X"]) }
        if file == "java" { return ([], ["-cp", "-classpath", "--class-path", "-p", "--module-path"]) }
        if file == "ruby" || file == "perl" { return (["-e"], ["-I", "-r"]) }
        return (["-e", "-p", "--eval", "--print"], ["-r", "--require", "--import", "--loader", "-C"])
    }

    private static func scriptPath(_ process: RunningProcess) -> String? {
        let arguments = Array(process.arguments.dropFirst())
        let flags = flags(of: process)
        var i = 0
        while i < arguments.count {
            let argument = arguments[i]
            if argument == "-jar" || argument == "-m" { return i + 1 < arguments.count ? arguments[i + 1] : nil }
            if flags.code.contains(argument) { return nil }
            if flags.withValue.contains(argument) { i += 2; continue }
            if !argument.isEmpty && !argument.hasPrefix("-") { return argument }
            i += 1
        }
        return nil
    }

    // MARK: - What may be shown

    /// True when any argument looks like it carries a secret; then only the
    /// program and its folder are shown.
    static func hasSecret(_ arguments: [String], userFlags: Bool = true) -> Bool {
        let names = ["token", "passw", "pwd", "secret", "key", "auth", "cred", "bearer", "cookie", "senha", "session", "signature"]
        for argument in arguments.dropFirst() {
            let lower = argument.lowercased()
            // The name part of "--api-key=…", "API_KEY=…" or "--token".
            let name = lower.prefix { $0 != "=" }
            if (lower.hasPrefix("-") || lower.contains("=")) && names.contains(where: name.contains) { return true }
            if names.contains(where: { lower.contains("\($0)=") }) || lower.contains("authorization:") || lower.hasPrefix("bearer ") { return true }
            if userFlags && ["-u", "--user", "-h", "--header"].contains(lower) { return true }
            // user:password@site
            if let scheme = lower.range(of: "://"), lower[scheme.upperBound...].prefix(while: { $0 != "/" }).contains("@") { return true }
        }
        return false
    }

    /// Long runs of mixed letters and digits: ids, hashes, tokens.
    private static func looksRandom(_ text: String) -> Bool {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).contains { piece in
            piece.count >= 20 && piece.contains(where: \.isNumber) && piece.contains(where: \.isLetter)
        }
    }

    private static func safeWord(_ text: String) -> String? {
        guard let first = text.first, first.isLetter, text.count <= 30, !looksRandom(text),
              text.allSatisfy({ $0.isLetter || $0.isNumber || "-_:.".contains($0) }) else { return nil }
        return text
    }

    private static func safeFile(_ text: String) -> String? {
        guard !text.contains("://"), !text.hasPrefix("-") else { return nil }
        let name = lastPart(text)
        guard !name.isEmpty, !looksRandom(name) else { return nil }
        return name.count <= 40 ? name : name.prefix(24) + "…" + name.suffix(12)
    }

    /// Only the site's name; the rest of an address often has a key in it.
    private static func site(_ text: String) -> String? {
        guard text.contains("://"), let host = URLComponents(string: text)?.host, !host.isEmpty else { return nil }
        return host
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    private static func lastPart(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    static func shortFolder(_ path: String?, home: String) -> String? {
        guard let path, path != "/" else { return nil }
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

/// An open app, with what the row needs.
struct WaitingApp: Identifiable {
    let candidate: WaitCandidate
    let icon: NSImage?
    var id: WatchedProcess { candidate.id }

    /// Apps with a Dock icon, except this one and the Finder, which never
    /// closes.
    @MainActor
    static func all() -> [WaitingApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.processIdentifier != getpid(),
                  app.bundleIdentifier != "com.apple.finder", let name = app.localizedName,
                  let start = ProcessTable.startDate(of: app.processIdentifier) else { return nil }
            return WaitingApp(
                candidate: WaitCandidate(process: WatchedProcess(pid: app.processIdentifier, startedAt: start, name: name, isApp: true)),
                icon: app.icon
            )
        }
        .sorted { $0.candidate.process.name.localizedStandardCompare($1.candidate.process.name) == .orderedAscending }
    }
}
