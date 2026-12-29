import Foundation

/// Minimal assertions for the logic that must not regress (what gets
/// removed, when a session ends…). The package has no test target because
/// the app is a single executable; `Nebula --check <area>` or `--check all`
/// runs these headless and exits non-zero on failure.
///
/// Rules: only throwaway files in a temp folder, no admin prompt, no real
/// lock, no window.
final class CheckRun {
    private(set) var passed = 0
    private(set) var failures: [String] = []

    func expect(_ condition: Bool, _ what: String) {
        if condition { passed += 1; print("  ok    \(what)") }
        else { failures.append(what); print("  FALHOU \(what)") }
    }

    func equal<T: Equatable>(_ a: T, _ b: T, _ what: String) {
        expect(a == b, a == b ? what : "\(what) — veio \(a), esperado \(b)")
    }

    /// A temp folder that is removed when `body` ends.
    func withTempFolder(_ body: (URL) async throws -> Void) async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nebula-check-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try await body(dir)
        } catch { expect(false, "erro inesperado: \(error)") }
        try? FileManager.default.removeItem(at: dir)
    }

    static let areas: [(name: String, run: (CheckRun) async -> Void)] = [
        ("uninstall", UninstallChecks.run),
        ("duplicates", DuplicatesChecks.run),
        ("power", PowerChecks.run),
        ("locks", LocksChecks.run),
        ("space", SpaceChecks.run),
        ("junk", JunkChecks.run),
        ("menubar", MenuBarChecks.run),
        ("awakeextras", AwakeExtrasChecks.run),
        ("openapps", OpenAppsChecks.run),
        ("audio", AudioChecks.run),
        ("language", LanguageChecks.run),
    ]

    /// Returns the process exit code.
    static func main(_ wanted: String) async -> Int32 {
        let chosen = areas.filter { wanted == "all" || $0.name == wanted }
        guard !chosen.isEmpty else { print("Área desconhecida: \(wanted)"); return 2 }
        // The expected texts are the ones in the code. "language" covers the rest.
        Language.current = .portuguese
        var failed = 0
        for area in chosen {
            print("== \(area.name)")
            let t = CheckRun()
            await area.run(t)
            print("   \(t.passed) ok, \(t.failures.count) falha(s)")
            failed += t.failures.count
        }
        return failed == 0 ? 0 : 1
    }
}
