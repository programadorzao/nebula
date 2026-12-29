import Foundation

/// The order that keeps an uninstall safe: the app goes first, and if macOS
/// refuses, none of its files is touched.
enum Uninstaller {
    typealias Trash = (_ urls: [URL], _ onProgress: @escaping @MainActor (Int, Int, URL) -> Void) async -> BulkRemovalResult

    struct Outcome {
        var appMoved = false
        var appError: Error?
        var leftovers = BulkRemovalResult()
        var cancelled = false
    }

    /// `app` is nil when it is already gone and only leftovers remain.
    static func run(app: URL?, leftovers: [URL], trash: Trash, onProgress: @escaping @MainActor (Int, Int, URL) -> Void) async -> Outcome {
        var outcome = Outcome()
        let offset = app == nil ? 0 : 1
        let total = leftovers.count + offset

        if let app {
            let result = await trash([app]) { _, _, url in onProgress(1, total, url) }
            guard result.succeeded.contains(app) else {
                outcome.appError = result.failures.first?.error
                outcome.cancelled = result.cancelled
                return outcome
            }
            outcome.appMoved = true
        }
        if !leftovers.isEmpty {
            outcome.leftovers = await trash(leftovers) { step, _, url in onProgress(step + offset, total, url) }
            outcome.cancelled = outcome.leftovers.cancelled
        }
        return outcome
    }

    /// nil when everything went as asked.
    static func message(for outcome: Outcome, appName: String, asked: Int) -> String? {
        let moved = outcome.leftovers.succeeded.count
        if let error = outcome.appError {
            return L("O macOS não deixou mover \(appName) para a Lixeira: \(error.localizedDescription) Nenhuma sobra foi tocada. Com esta tela aberta, arraste o app para a Lixeira pelo Finder, que pede a senha, e clique em Remover de novo para tirar as sobras.")
        }
        var parts: [String] = []
        if outcome.cancelled {
            parts.append(outcome.appMoved
                ? L("Cancelado. \(appName) e \(moved) de \(asked) sobras já foram para a Lixeira.")
                : L("Cancelado. \(moved == 0 ? L("Nada foi movido.") : L("\(moved) de \(asked) sobras já foram para a Lixeira."))"))
        }
        if outcome.leftovers.hasFailures {
            let failures = outcome.leftovers.failures
            let names = failures.prefix(3).map { $0.url.lastPathComponent }.joined(separator: ", ")
            parts.append(L("Não foi possível mover \(failures.count == 1 ? L("1 sobra") : L("\(failures.count) sobras")): \(names)\(failures.count > 3 ? "…" : ".")"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
