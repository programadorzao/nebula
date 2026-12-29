import Foundation

/// Checks for: lixo do sistema, início e tune-up. Run with `Nebula --check junk`.
enum JunkChecks {
    static func run(_ t: CheckRun) async {
        await projects(t)
        await categories(t)
        selection(t)
        await store(t)
        await cancellation(t)
        texts(t)
        tuneUp(t)
    }

    // MARK: Fixtures

    /// Creates `path` (with its folders) holding a few bytes.
    private static func write(_ path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FS.fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 5_000).write(to: url)
    }

    private static func item(_ path: String, _ size: Int64 = 10, selected: Bool = true) -> JunkItem {
        JunkItem(url: URL(fileURLWithPath: path), size: size, selected: selected)
    }

    /// Defaults of their own, so the owner's preferences stay untouched.
    @MainActor
    private static func withPreferences(home: URL, _ body: @MainActor (JunkPreferences) async throws -> Void) async rethrows {
        // A path instead of a name keeps the file in the temp folder too.
        let suite = home.appendingPathComponent("check-preferences").path
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try await body(JunkPreferences(defaults: defaults, home: home))
    }

    // MARK: Project folders

    private static func projects(_ t: CheckRun) async {
        await t.withTempFolder { home in
            let expected = [
                "work/site/node_modules", "work/site/.next", "work/site/.turbo", "work/site/dist",
                "work/app/.build", "work/rust/target", "work/java/target", "work/droid/build",
            ]
            for path in ["work/site/package.json", "work/app/Package.swift", "work/rust/Cargo.toml", "work/java/pom.xml", "work/droid/build.gradle.kts"] + expected.map({ $0 + "/x" }) {
                try write(path, in: home)
            }
            // Nothing here may show up.
            for path in [
                "work/photos/build/x", "work/photos/dist/x", "work/photos/target/x", "work/photos/.build/x",   // no marker
                "work/loose/node_modules/lib/package.json", "work/loose/node_modules/lib/dist/x",              // installed package
                "work/site/node_modules/lib/package.json", "work/site/node_modules/lib/dist/x",                // nested match
                "work/.tools/ext/package.json", "work/.tools/ext/dist/x",                                      // hidden folder
                "work/site/.git/package.json", "work/site/.git/dist/x",
                "work/Thing.app/Contents/package.json", "work/Thing.app/Contents/dist/x",                      // package
                "Library/ext/package.json", "Library/ext/dist/x",
            ] { try write(path, in: home) }
            try FS.fm.createSymbolicLink(at: home.appendingPathComponent("work/loop"), withDestinationURL: home.appendingPathComponent("work"))

            func found(_ roots: [String]) async throws -> [JunkItem] {
                try await JunkScanner(home: home).scan(projectRoots: roots.map { home.appendingPathComponent($0) })
                    .first { $0.kind == .projectArtifacts }!.items
            }
            let keys = Set(expected.map { JunkRules.key(for: home.appendingPathComponent($0)) })
            let items = try await found(["work"])
            t.equal(Set(items.map(\.key)), keys, "acha as pastas de build com o arquivo do projeto ao lado, e só elas")
            t.equal(items.count, expected.count, "nenhuma pasta de build repetida")
            t.expect(items.allSatisfy { !$0.selected }, "pastas de projeto começam desmarcadas")
            t.equal(items.first { $0.key.hasSuffix("app/.build") }?.name, "app · .build", "mostra o nome do projeto")
            let overlapping = try await found(["work", "work/site", ""])
            t.equal(overlapping.map(\.key).sorted(), keys.sorted(), "pastas escolhidas uma dentro da outra não repetem nem entram em ~/Library")
        }

        await t.withTempFolder { home in
            try write("a/.hidden/x", in: home)
            t.expect(FS.allocatedSize(of: home.appendingPathComponent("a")) >= 5_000, "o tamanho conta arquivos em pastas ocultas")
        }

        let home = URL(fileURLWithPath: "/Users/fulano")
        for path in ["/", "/Users", "/Library/Foo", "/opt/homebrew", "/Users/fulano/Library", "/Users/fulano/Library/Caches"] {
            t.expect(JunkRules.refusal(forProjectFolder: URL(fileURLWithPath: path), home: home) != nil, "recusa \(path) como pasta de projetos")
        }
        for path in ["/Users/fulano", "/Users/fulano/Desktop/Library app", "/Volumes/Disco/code"] {
            t.expect(JunkRules.refusal(forProjectFolder: URL(fileURLWithPath: path), home: home) == nil, "aceita \(path) como pasta de projetos")
        }
    }

    // MARK: Categories

    private static func categories(_ t: CheckRun) async {
        t.equal(JunkRules.cacheCategory(forFolder: "Yarn"), .devCaches, "Yarn é cache de desenvolvimento")
        t.equal(JunkRules.cacheCategory(forFolder: "org.cocoapods"), .devCaches, "CocoaPods é cache de desenvolvimento")
        t.equal(JunkRules.cacheCategory(forFolder: "com.anthropic.claudefordesktop"), .aiTools, "Claude é ferramenta de IA")
        t.equal(JunkRules.cacheCategory(forFolder: "com.x.bundler"), .userCaches, "\"bun\" não pega bundler")
        t.equal(JunkRules.cacheCategory(forFolder: "com.x.pipeline"), .userCaches, "\"pip\" não pega pipeline")

        await t.withTempFolder { home in
            for name in ["Yarn", "claude-cli-nodejs", "com.x.App", "com.x.App.ShipIt"] { try write("Library/Caches/\(name)/x", in: home) }
            try write(".cache/x", in: home)
            try write("outside/x", in: home)
            try FS.fm.createSymbolicLink(at: home.appendingPathComponent("Library/Caches/link"), withDestinationURL: home.appendingPathComponent("outside"))
            let result = try await JunkScanner(home: home).scan(projectRoots: [])
            func names(_ kind: JunkCategoryKind) -> [String] { result.first { $0.kind == kind }!.items.map(\.name).sorted() }
            t.equal(names(.userCaches), ["com.x.App", "com.x.App.ShipIt"], "caches comuns, sem os que têm categoria própria e sem links")
            t.equal(names(.devCaches), ["Yarn"], "Yarn só em desenvolvimento")
            t.equal(names(.aiTools), ["claude-cli-nodejs"], "Claude só em IA")
            let all = result.flatMap(\.items).map(\.key)
            t.equal(all.count, Set(all).count, "nenhum caminho em duas categorias")
        }

        let deduped = JunkRules.deduplicated([
            JunkCategoryResult(kind: .userCaches, items: [item("/a/x"), item("/a/y")]),
            JunkCategoryResult(kind: .devCaches, items: [item("/a/../a/x/"), item("/a/z")]),
        ])
        t.equal(deduped.map { $0.items.map(\.key) }, [["/a/x", "/a/y"], ["/a/z"]], "o mesmo caminho fica na primeira categoria")
    }

    // MARK: Selection

    private static func selection(_ t: CheckRun) {
        let nested = [JunkCategoryResult(kind: .dotCache, items: [item("/h/.cache", 100), item("/h/.cache2", 7)]),
                      JunkCategoryResult(kind: .projectArtifacts, items: [item("/h/.cache/p/dist", 40), item("/h/p/dist", 5, selected: false)])]
        t.equal(JunkRules.itemsToRemove(nested).map(\.key), ["/h/.cache", "/h/.cache2"], "item dentro de outro marcado não é removido duas vezes")
        t.equal(JunkRules.totals(nested).selected, 107, "nem contado duas vezes")
        t.equal(JunkRules.totals(nested).others, 5, "o que não está marcado é somado à parte")

        let running: Set<String> = ["com.x.App"]
        t.expect(JunkRules.isCacheOfRunningApp("com.x.App", runningBundleIDs: running), "cache de app aberto")
        t.expect(JunkRules.isCacheOfRunningApp("com.x.App.ShipIt", runningBundleIDs: running), "cache .ShipIt de app aberto")
        for other in ["com.x.AppPro", "com.x", "com.x.App.helper", "App"] {
            t.expect(!JunkRules.isCacheOfRunningApp(other, runningBundleIDs: running), "\(other) não é do app aberto")
        }

        let raw = [JunkCategoryResult(kind: .userCaches, items: [item("/c/com.x.App"), item("/c/com.y"), item("/c/com.z")]),
                   JunkCategoryResult(kind: .installers, items: [item("/d/a.dmg", selected: false)])]
        func selected(_ context: JunkScanContext) -> [String] { JunkRules.apply(context, to: raw).flatMap(\.items).filter(\.selected).map(\.key) }
        t.equal(selected(.init(runningBundleIDs: running)), ["/c/com.y", "/c/com.z"], "cache de app aberto começa desmarcado")
        t.equal(selected(.init(neverRemove: ["/c/com.y"])), ["/c/com.x.App", "/c/com.z"], "nunca remover não é marcado")
        t.equal(selected(.init(neverRemove: ["/c/com.y"], choices: ["/c/com.y": .init(selected: true)])), ["/c/com.x.App", "/c/com.z"], "nunca remover vale mais que a marcação")
        t.equal(selected(.init(choices: ["/c/com.z": .init(selected: false), "/d/a.dmg": .init(selected: true)])), ["/c/com.x.App", "/c/com.y", "/d/a.dmg"], "as escolhas feitas à mão valem")
        t.expect(!selected(.init(choices: ["/c/com.x.App": .init(selected: true)], runningBundleIDs: running)).contains("/c/com.x.App"), "app que abriu depois da marcação volta a desmarcado")
        t.expect(selected(.init(choices: ["/c/com.x.App": .init(selected: true, appWasOpen: true)], runningBundleIDs: running)).contains("/c/com.x.App"), "marcado já com o aviso continua marcado")
        t.expect(JunkRules.isProtected("/h/a", by: ["/h/a/b"]), "pasta que contém um protegido também é protegida")
        t.expect(JunkRules.isProtected("/h/a/b/c", by: ["/h/a/b"]), "o que está dentro de um protegido também")
        t.expect(!JunkRules.isProtected("/h/a/bc", by: ["/h/a/b"]), "nome parecido não é protegido")
    }

    // MARK: Store

    @MainActor
    private static func store(_ t: CheckRun) async {
        await t.withTempFolder { home in
            for name in ["com.a", "com.b", "com.c", "com.open"] { try write("Library/Caches/\(name)/x", in: home) }
            try write("Dev/p/package.json", in: home)
            try write("Dev/p/node_modules/x", in: home)
            try write("Projects/q/x", in: home)

            await withPreferences(home: home) { preferences in
                @MainActor func make() -> JunkStore { JunkStore(scanner: JunkScanner(home: home), preferences: preferences, runningApps: { ["com.open"] }) }
                let store = make()
                @MainActor func row(_ name: String) -> JunkItem? { store.categories.flatMap(\.visibleItems).first { $0.url.lastPathComponent == name } }

                t.equal(store.projectFolders.map(\.lastPathComponent), ["Projects"], "sem nada salvo, usa Developer e Projects")
                t.equal(preferences.suggestedFolders.map(\.lastPathComponent), ["Dev"], "sugere as pastas comuns que existem")
                store.addProjectFolders([home.appendingPathComponent("Dev"), home.appendingPathComponent("Dev/")])
                t.expect(store.addProjectFolders([home.appendingPathComponent("Library")]) != nil, "recusa ~/Library")
                t.equal(store.projectFolders.count, 2, "pasta repetida ou recusada não entra")

                store.startScan()
                await store.settle()
                t.expect(store.scannedAt != nil && !store.isScanning, "a busca termina")
                t.expect(row("node_modules") != nil, "procura nas pastas escolhidas")
                t.expect(row("com.open")?.selected == false && row("com.open")?.appIsOpen == true, "app aberto desmarcado, com aviso")

                let last = store.scannedAt
                store.prepareForReview()
                t.expect(!store.isScanning && store.scannedAt == last, "a revisão usa o resultado do Início sem buscar de novo")

                if let b = row("com.b") { store.toggle(b) }
                if let c = row("com.c") { store.setNeverRemove(c.key, true) }
                t.expect(row("com.c") == nil, "nunca remover some da lista")

                store.clean(permanently: true)
                await store.settle()
                t.expect(!FS.exists(home.appendingPathComponent("Library/Caches/com.a")), "remove o que está marcado")
                for kept in ["Library/Caches/com.b", "Library/Caches/com.c", "Library/Caches/com.open", "Dev/p/node_modules"] {
                    t.expect(FS.exists(home.appendingPathComponent(kept)), "não remove \(kept)")
                }
                t.expect(row("com.b")?.selected == false, "o desmarcado continua desmarcado depois da limpeza")

                let reopened = make()
                t.equal(reopened.projectFolders.count, 2, "pastas de projetos ficam salvas")
                t.equal(reopened.neverRemove.count, 1, "nunca remover fica salvo")
                if let path = store.neverRemove.first { store.setNeverRemove(path, false) }
                t.expect(row("com.c") != nil && preferences.neverRemove.isEmpty, "desfazer traz o item de volta")

                store.startScan()
                store.cancelScan()
                await store.settle()
                t.expect(!store.isScanning && row("com.b") != nil, "cancelar a busca mantém o resultado anterior")

                FileRemover.announce(BulkRemovalResult(succeeded: [home.appendingPathComponent("Library/Caches")]))
                t.expect(row("com.b") == nil, "o que outra tela removeu sai da lista")
            }
        }
    }

    private static func cancellation(_ t: CheckRun) async {
        await t.withTempFolder { home in
            try write("Library/Caches/com.a/x", in: home)
            try write("w/p/package.json", in: home)
            try write("w/p/dist/x", in: home)
            let steps = StepCounter()
            let task = Task {
                try await JunkScanner(home: home).scan(projectRoots: [home.appendingPathComponent("w")]) { _, step, _ in
                    steps.last = step
                    if step == 2 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            let result = await task.result
            if case .failure(let error) = result { t.expect(error is CancellationError, "busca cancelada não devolve lista pela metade") }
            else { t.expect(false, "busca cancelada não devolve lista pela metade") }
            let last = await steps.last
            t.expect(last <= 3, "busca cancelada para logo (parou na etapa \(last))")

            let search = Task { () -> Int in
                withUnsafeCurrentTask { $0?.cancel() }
                return FS.findDirectories(named: ["dist"], under: [home]).count
            }
            t.equal(await search.value, 0, "busca de pastas para quando cancelada")
        }
    }

    @MainActor private final class StepCounter {
        nonisolated init() {}
        var last = 0
    }

    // MARK: Texts

    private static func texts(_ t: CheckRun) {
        let url = URL(fileURLWithPath: "/tmp/x")
        let trashed = JunkRules.summary(of: BulkRemovalResult(succeeded: [url]), bytes: 1_000, permanently: false)
        t.expect(trashed.message.contains("esvaziar a Lixeira") && !trashed.message.contains("liberad"), "mover para a Lixeira não promete espaço")
        let deleted = JunkRules.summary(of: BulkRemovalResult(succeeded: [url]), bytes: 1_000, permanently: true)
        t.expect(!deleted.message.contains("Lixeira"), "apagar de vez não fala em Lixeira")
        t.equal(JunkRules.summary(of: BulkRemovalResult(cancelled: true), bytes: 0, permanently: false).title, "Limpeza cancelada", "limpeza cancelada é dita")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        let now = date(21, 22)   // Monday
        func when(_ d: Date) -> String { HomeText.when(d, now: now, calendar: calendar) }
        t.equal(when(date(21, 23)), "hoje às 23:00", "evento de hoje")
        t.equal(when(date(22, 7, 5)), "amanhã às 07:05", "evento de amanhã, mesmo a menos de 24 h")
        t.equal(when(date(25, 9)), "sexta às 09:00", "evento na semana")
        t.equal(when(date(28, 9)), "28/12 às 09:00", "evento no mesmo dia da outra semana mostra a data")
        t.equal(HomeText.locks([.screen, .keyboard]), "Bloqueado: teclado, tela", "bloqueios ativos")
    }

    // MARK: Tune-up

    private static func tuneUp(_ t: CheckRun) {
        func status(_ code: Int32, _ output: String) -> TuneUpTaskStatus {
            TuneUpRunner.status(for: .freeMemory, .init(exitCode: code, output: output))
        }
        t.equal(status(1, "0:55: execution error: User canceled. (-128)\n"), .cancelled, "senha cancelada (inglês) não é erro")
        t.equal(status(1, "0:55: execution error: O usuário cancelou. (-128)\n"), .cancelled, "senha cancelada (português) não é erro")
        t.equal(status(1, "falhou\n"), .failure("falhou"), "erro de verdade continua erro")
        t.expect(status(0, "(-128)") != .cancelled, "sucesso não vira cancelamento")

        let output = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-12-28-101112.local
        com.apple.os.update-0123456789ABCDEF
        com.apple.TimeMachine.2026-12-27-090000.local
        com.apple.TimeMachine.2026-12-27; rm -rf x.local
        """
        t.equal(TuneUpRunner.snapshotDates(in: output), ["2026-12-28-101112", "2026-12-27-090000"], "só datas de snapshots do Time Machine")
        t.equal(TuneUpRunner.snapshotDates(in: "Snapshots for disk /:\n"), [], "nenhum snapshot")
        t.equal(TuneUpRunner.snapshotStatus(before: 3, after: 0), .success("3 snapshots apagados. Não resta nenhum."), "apagou todos")
        t.equal(TuneUpRunner.snapshotStatus(before: 3, after: 1), .success("2 snapshots apagados; resta 1."), "apagou parte")
        t.equal(TuneUpRunner.snapshotStatus(before: 2, after: 2), .failure("Nenhum snapshot foi apagado: restam 2."), "não apagou nada")

        t.expect(!TuneUpRunner.launchServicesSteps.joined().contains("-kill"), "\"Abrir com\" não usa a opção que a Apple removeu")
        t.equal(TuneUpTaskID.allCases.filter { $0.confirmation != nil }, [.reindexSpotlight, .rebuildFonts, .deleteSnapshots], "Spotlight, Fontes e Snapshots pedem confirmação")
    }
}
