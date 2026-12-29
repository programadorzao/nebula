import Foundation

/// Headless, read-only exercise of every scanner against the real filesystem.
/// Invoked with `swift run Nebula --selftest`. Never deletes, never writes,
/// never runs a Tune-up command — it only proves the scanners find real data.
enum SelfTest {
    static func run() async {
        print("==================== Nebula · self-test (somente leitura) ====================")

        await testJunk()
        await testLarge()
        await testStartup()
        await testDisks()
        await testTrash()
        await testLens()
        await testDuplicates()
        await testApps()

        print("================================ fim do self-test ===============================")
    }

    private static func testJunk() async {
        section("Lixo do Sistema (JunkScanner)")
        let scanner = JunkScanner()
        let results = (try? await scanner.scan(projectRoots: JunkPreferences().projectFolders)) ?? []
        for category in results where !category.items.isEmpty {
            print("  • \(category.kind.title): \(category.items.count) item(ns), \(ByteFormat.string(category.totalSize))")
            for item in category.items.prefix(3) {
                print("      - \(item.url.path)  (\(ByteFormat.string(item.size)))")
            }
        }
        let empty = results.filter { $0.items.isEmpty }.map { $0.kind.title }
        if !empty.isEmpty { print("  (vazio: \(empty.joined(separator: ", ")))") }
    }

    private static func testLarge() async {
        section("Grandes e Antigos (LargeFilesScanner)")
        let scanner = LargeFilesScanner()
        let files = await scanner.scan(root: FS.home, minimumSize: 200 * 1_048_576) ?? []
        print("  Encontrados \(files.count) arquivo(s) ≥ 200 MB em \(FS.home.path)")
        for file in files.prefix(5) {
            print("      - \(file.url.path)  (\(ByteFormat.string(file.size)), \(file.kind.title))")
        }
    }

    private static func testStartup() async {
        section("Itens de Login (StartupItemsScanner)")
        let scanner = StartupItemsScanner()
        let items = await scanner.scan()
        for item in items {
            print("  • [\(item.kind.title)] \(item.name)\(item.enabled ? "" : " (desativado)")")
        }
        if items.isEmpty { print("  Nada encontrado.") }
    }

    private static func testDisks() async {
        section("Discos (DisksScanner)")
        let scanner = DisksScanner()
        let volumes = await scanner.scan()
        for volume in volumes {
            print("  • \(volume.name) — \(ByteFormat.string(volume.availableCapacity)) livres de \(ByteFormat.string(volume.totalCapacity)) (interno: \(volume.isInternal), removível: \(volume.isRemovable))")
        }
    }

    private static func testTrash() async {
        section("Lixeira (TrashManager)")
        let manager = TrashManager()
        let info = await manager.scan()
        print("  acesso total ao disco: \(info.hasAccess ? "sim" : "NÃO (é isso que mostra a Lixeira vazia na UI)")")
        print("  \(info.items.count) item(ns), total \(ByteFormat.string(info.totalSize))")
        for item in info.items.prefix(5) {
            print("      - \(item.url.lastPathComponent) (\(ByteFormat.string(item.size)))")
        }
    }

    private static func testLens() async {
        section("Lupa de Espaço (LensScanner)")
        let root = LensScanner.root
        let cache = SizeCache()
        let nodes = LensScanner.children(of: root)
            .map { LensNode(url: $0, size: LensScanner.size(of: $0, cache: cache) ?? 0, isDirectory: LensScanner.isDirectory($0)) }
            .sorted { $0.size > $1.size }
        let counted = nodes.reduce(Int64(0)) { $0 + $1.size }
        print("  Itens de / (Mac inteiro), por tamanho — somados \(ByteFormat.string(counted)), disco usado \(LensScanner.usedOnStartupDisk().map(ByteFormat.string) ?? "?"), acesso total: \(LensScanner.hasFullDiskAccess):")
        for node in nodes.prefix(14) {
            print("      - \(node.name)  (\(ByteFormat.string(node.size)))\(node.isDirectory ? "/" : "")")
        }
        // Drilling down must come from the cache, and add up.
        let home = FS.home.path
        let cached = cache.size(of: home)
        let start = Date()
        let children = LensScanner.children(of: FS.home).map { LensScanner.size(of: $0, cache: cache) ?? 0 }.reduce(0, +)
        print("  \(home): em cache \(cached.map(ByteFormat.string) ?? "não"), soma dos filhos \(ByteFormat.string(children)) em \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
    }

    private static func testDuplicates() async {
        section("Duplicados (DuplicateFinder) — pasta de teste sintética")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cleanapp-selftest-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let content = Data(repeating: 0x42, count: 10_000)
            let a = tmp.appendingPathComponent("a.bin")
            let b = tmp.appendingPathComponent("subfolder/b.bin")
            let c = tmp.appendingPathComponent("c-unique.bin")
            try FileManager.default.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: a)
            try content.write(to: b)
            try Data(repeating: 0x99, count: 10_000).write(to: c)

            let finder = DuplicateFinder()
            let groups = await finder.scan(roots: [tmp])?.groups ?? []
            print("  Criei 2 arquivos idênticos + 1 diferente em \(tmp.path)")
            print("  Grupos de duplicados encontrados: \(groups.count)")
            for group in groups {
                print("      grupo de \(ByteFormat.string(group.size)):")
                for f in group.files { print("        - \(f.url.path) (manter: \(f.keep))") }
            }
            try? FileManager.default.removeItem(at: tmp)
        } catch {
            print("  Falha ao montar teste sintético: \(error)")
        }
    }

    private static func testApps() async {
        section("Apps instalados (AppsScanner)")
        let scanner = AppsScanner()
        let apps = await scanner.scanApplications()
        print("  \(apps.count) app(s) em /Applications")
        for app in apps.prefix(5) {
            print("      - \(app.name)  [\(app.bundleIdentifier ?? "sem bundle id")]  (\(ByteFormat.string(app.size)))")
        }

        if let sample = apps.first(where: { $0.bundleIdentifier != nil }) {
            print("  Sobras de \"\(sample.name)\" (somente leitura, nada é removido):")
            let leftovers = await scanner.scanLeftovers(for: sample)
            if leftovers.isEmpty {
                print("      Nenhuma sobra encontrada.")
            } else {
                for leftover in leftovers.prefix(6) {
                    print("      - \(leftover.url.path)  (\(ByteFormat.string(leftover.size)))")
                }
            }
        }
    }

    private static func section(_ title: String) {
        print("\n--- \(title) ---")
    }

    /// Proves the partial-failure fix: one URL that can't be removed must
    /// never stop the others from being removed, and the result must say
    /// exactly which is which. All against throwaway files, nothing real.
    static func runRemovalTest() async {
        section("BulkRemovalResult — arquivo inexistente no meio não trava os outros")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nebula-removal-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let good1 = tmp.appendingPathComponent("a.txt")
        let bad = tmp.appendingPathComponent("does-not-exist.txt")
        let good2 = tmp.appendingPathComponent("b.txt")
        try? "a".write(to: good1, atomically: true, encoding: .utf8)
        try? "b".write(to: good2, atomically: true, encoding: .utf8)
        // `bad` is deliberately never created.

        let result = FS.moveToTrash([good1, bad, good2])
        print("  tentados: \(result.attempted)  sucesso: \(result.succeeded.count)  falhas: \(result.failures.count)")
        print("  sucesso inclui a.txt: \(result.succeeded.contains(good1))")
        print("  sucesso inclui b.txt (depois do que falhou): \(result.succeeded.contains(good2))")
        print("  falha é a inexistente: \(result.failures.first?.url == bad)")

        let ok = result.succeeded.contains(good1) && result.succeeded.contains(good2) && result.failures.count == 1
        print(ok ? "  ✅ PASSOU: item ruim não travou os outros dois" : "  ❌ FALHOU")

        try? FileManager.default.removeItem(at: tmp)

        await runFileRemoverProgressTest()
    }

    /// Proves FileRemover's progress callback fires once per item, in order,
    /// 1...N — the live "N de M" bar in the UI depends on this being honest.
    static func runFileRemoverProgressTest() async {
        section("FileRemover — progresso item a item (atua fora da main thread)")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nebula-remover-progress-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let count = 25
        var urls: [URL] = []
        for i in 0..<count {
            let url = tmp.appendingPathComponent("file-\(i).txt")
            try? "x".write(to: url, atomically: true, encoding: .utf8)
            urls.append(url)
        }

        var observedSteps: [Int] = []
        let remover = FileRemover()
        let result = await remover.moveToTrash(urls) { step, total, _ in
            observedSteps.append(step)
            if step == 1 { print("  primeiro progresso: \(step) de \(total)") }
            if step == total { print("  último progresso: \(step) de \(total)") }
        }

        let inOrder = observedSteps == Array(1...count)
        print("  arquivos: \(count)  removidos: \(result.succeeded.count)  callbacks recebidos: \(observedSteps.count)")
        print(inOrder && result.succeeded.count == count ? "  ✅ PASSOU: progresso 1…\(count) em ordem, todos removidos" : "  ❌ FALHOU")

        try? FileManager.default.removeItem(at: tmp)
    }
}
