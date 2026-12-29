import AppKit

/// `Nebula --launch-check`: opens the real interface (window, menus and menu
/// bar item) for a few seconds and measures whether the main thread keeps
/// answering. The logic checks and `--render` never start the app's scenes,
/// so a launch that hangs goes unnoticed by both.
/// Also goes through the screens, except Itens de Login, which makes macOS
/// ask for permission. Uses its own preferences and shared store, like `--render`.
enum LaunchCheck {
    static func start(seconds: Double = 14) {
        SharedStore.suiteInUse = "nebula-render"
        let main = mach_thread_self()   // called on the main thread
        let thread = Thread {
            Thread.sleep(forTimeInterval: 2)   // the first drawing may be slow
            let screens = Channel.allCases.filter { $0 != .startup }
            var asked = 0, late = 0, slow: Set<String> = [], windowSeen = false
            let began = Date()
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                let screen = screens[min(screens.count - 1, Int(Date().timeIntervalSince(began) / seconds * Double(screens.count)))]
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if Navigator.shared.selection != screen { Navigator.shared.selection = screen }
                        if NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { windowSeen = true }
                    }
                    answered.signal()
                }
                asked += 1
                if answered.wait(timeout: .now() + 1) == .timedOut { late += 1; slow.insert(screen.title) }
                Thread.sleep(forTimeInterval: 0.2)
            }
            let cpu = cpuSeconds(of: main)
            print("respondeu \(asked - late) de \(asked), \(String(format: "%.1f", cpu)) s de CPU na interface em \(Int(seconds + 2)) s")
            if !windowSeen { print("a janela não apareceu") }
            if !slow.isEmpty { print("demorou em: \(slow.sorted().joined(separator: ", "))") }
            // Busy most of the time is a loop too, even if it still answers.
            let ok = late == 0 && windowSeen && cpu < seconds / 2
            print(ok ? "ok: o app abre e responde" : "FALHA: o app abre travado")
            exit(ok ? 0 : 1)
        }
        thread.start()
    }

    /// Only that thread: the scans use plenty of CPU on others, as they should.
    private static func cpuSeconds(of thread: thread_t) -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return .infinity }
        return Double(info.user_time.seconds + info.system_time.seconds)
            + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    }
}
