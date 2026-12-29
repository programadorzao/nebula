import Foundation

// `dispatchMain()` (not a semaphore + `.wait()`) because some self-tests now
// hop onto `@MainActor` closures (FileRemover's progress callback) — a
// blocking `wait()` on the main thread starves the Main Actor's executor and
// deadlocks. `dispatchMain()` parks the thread but keeps the main dispatch
// queue (and therefore the Main Actor) running.
if CommandLine.arguments.contains("--selftest") {
    Task {
        await SelfTest.run()
        exit(0)
    }
    dispatchMain()
} else if CommandLine.arguments.contains("--selftest-removal") {
    // Exercises BulkRemovalResult against throwaway files in a temp folder
    // only — never touches anything real. Separate flag because, unlike
    // --selftest, this one does delete something (its own fixtures).
    Task {
        await SelfTest.runRemovalTest()
        exit(0)
    }
    dispatchMain()
} else if let i = CommandLine.arguments.firstIndex(of: "--check") {
    // Logic checks, see Checks/CheckRun.swift.
    let area = CommandLine.arguments.dropFirst(i + 1).first ?? "all"
    Task { exit(await CheckRun.main(area)) }
    dispatchMain()
} else if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 1 {
    // Draws the screens to PNG files, see Checks/RenderScreens.swift.
    MainActor.assumeIsolated { RenderScreens.main(folder: CommandLine.arguments[i + 1], only: Array(CommandLine.arguments.dropFirst(i + 2))) }
} else {
    // See Checks/LaunchCheck.swift.
    if CommandLine.arguments.contains("--launch-check") { LaunchCheck.start() }
    NebulaMain.main()
}
