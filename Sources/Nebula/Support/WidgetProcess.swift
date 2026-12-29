import Foundation
import WidgetKit

/// macOS keeps the widgets' process alive for days, and replacing the app
/// doesn't end it: the old version goes on drawing the widgets, with no idea
/// of anything newer (a language, a setting). So the app ends that process
/// when the file it came from has been replaced, and macOS starts the new one.
enum WidgetProcess {
    /// nil outside the packaged app (`swift run`).
    private static var executable: String? {
        Bundle.main.builtInPlugInsURL?.appendingPathComponent("NebulaWidgets.appex/Contents/MacOS/NebulaWidgets").path
    }

    static func restartIfReplaced() {
        guard let executable, let replacedAt = replacementDate(of: executable) else { return }
        Task.detached(priority: .utility) {
            let old = outdated(ProcessTable.withPaths(), executable: executable, replacedAt: replacedAt)
            guard !old.isEmpty else { return }
            await end(old)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// When the file was put there. The modification date won't do: a copy
    /// made in the Finder keeps the one from the build.
    static func replacementDate(of path: String) -> Date? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_ctimespec.tv_sec) + TimeInterval(info.st_ctimespec.tv_nsec) / 1_000_000_000)
    }

    /// Only this app's own widgets, and only from before the replacement.
    static func outdated(_ processes: [RunningProcess], executable: String, replacedAt: Date) -> [RunningProcess] {
        processes.filter { $0.path == executable && $0.startedAt < replacedAt }
    }

    /// Asks first; insists with whatever is still there two seconds later.
    static func end(_ processes: [RunningProcess]) async {
        func running() -> [RunningProcess] { processes.filter { ProcessTable.startDate(of: $0.pid) == $0.startedAt } }
        running().forEach { kill($0.pid, SIGTERM) }
        for _ in 0..<20 where !running().isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        running().forEach { kill($0.pid, SIGKILL) }
    }
}
