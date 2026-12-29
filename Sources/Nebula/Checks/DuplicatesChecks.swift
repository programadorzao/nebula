import Foundation

/// Checks for: duplicados e grandes e antigos. Run with `Nebula --check duplicates`.
/// Fixtures are deleted, never trashed, so the user's Trash stays clean.
enum DuplicatesChecks {
    static func run(_ t: CheckRun) async {
        await finding(t)
        await choosing(t)
        await removing(t)
        await removalCancelled(t)
        await duplicatesScreen(t)
        await largeScanning(t)
        largeFiltering(t)
        await largeScreen(t)
        wording(t)
    }

    // MARK: - Fixtures

    private static let day: TimeInterval = 86_400

    @discardableResult
    private static func write(_ url: URL, _ byte: UInt8, count: Int = 100_000, daysAgo: Double = 1) throws -> URL {
        try FS.fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: byte, count: count).write(to: url)
        try FS.fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -daysAgo * day)], ofItemAtPath: url.path)
        return url
    }

    private static func scan(_ roots: [URL], includeSkipped: Bool = false) async -> DuplicateScan {
        await DuplicateFinder().scan(roots: roots, includeSkipped: includeSkipped) ?? DuplicateScan()
    }

    private static func names(_ group: DuplicateGroup?) -> [String] { group?.files.map(\.url.lastPathComponent) ?? [] }

    @MainActor
    private static func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    // MARK: - Duplicados

    private static func finding(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let a = try write(dir.appendingPathComponent("a.bin"), 1)
            let b = try write(dir.appendingPathComponent("sub/b.bin"), 1)
            try write(dir.appendingPathComponent("other.bin"), 2)
            let sub = dir.appendingPathComponent("sub")

            for (roots, what) in [([dir, sub], "pasta e subpasta"), ([sub, dir], "subpasta e pasta"), ([dir, dir], "mesma pasta duas vezes")] {
                let groups = await scan(roots).groups
                t.equal(groups.map(\.files.count), [2], "\(what): cada arquivo entra uma vez")
            }
            t.expect(await scan([dir]).groups.flatMap(\.removals).isEmpty, "nada vem marcado")

            // Only one real file left under `sub`, reached in three ways.
            let link = dir.appendingPathComponent("link")
            try FS.fm.createSymbolicLink(at: link, withDestinationURL: sub)
            try FS.fm.createSymbolicLink(at: sub.appendingPathComponent("b-link.bin"), withDestinationURL: b)
            t.expect(await scan([sub, link]).groups.isEmpty, "link simbólico não vira duplicado")

            try FS.fm.linkItem(at: b, to: sub.appendingPathComponent("b-hard.bin"))
            t.expect(await scan([sub]).groups.isEmpty, "hard link não vira duplicado")
            let linked = await scan([dir]).groups.first
            t.equal(linked?.files.count, 2, "hard link junto com cópia de verdade: dois arquivos")
            let hard = linked?.files.first { $0.url.path.contains("/sub/") }
            t.expect(hard?.isHardLinked == true && hard?.reclaimable == 0 && hard?.paths.count == 2, "hard link não conta como espaço a liberar")
            t.expect(FS.exists(a), "a busca não mexe em nada")
        }

        await t.withTempFolder { dir in
            try write(dir.appendingPathComponent("a.bin"), 1)
            for path in ["node_modules/a.bin", ".git/a.bin", "Foo.app/Contents/a.bin", "Fotos.photoslibrary/a.bin", ".escondida/a.bin"] {
                try write(dir.appendingPathComponent(path), 1)
            }
            try write(dir.appendingPathComponent("my_node_modules/a.bin"), 1)
            let normal = await scan([dir])
            t.equal(normal.groups.first?.files.count, 2, "pula pacotes e pastas de projeto pelo nome exato")
            t.equal(normal.skippedFolders, 4, "conta o que pulou")
            t.equal(await scan([dir], includeSkipped: true).groups.first?.files.count, 6, "a opção inclui pacotes e pastas de projeto")
            let picked = dir.appendingPathComponent("node_modules")
            t.equal(await scan([dir, picked]).groups.first?.files.count, 3, "pasta escolhida pelo usuário é lida mesmo se seria pulada")
        }

        await t.withTempFolder { dir in
            // Same first 64 KB, same size, different ending.
            var one = Data(repeating: 7, count: 200_000), two = one
            one.append(1); two.append(2)
            try one.write(to: dir.appendingPathComponent("1.bin"))
            try two.write(to: dir.appendingPathComponent("2.bin"))
            t.expect(await scan([dir]).groups.isEmpty, "começo igual e fim diferente não é duplicado")

            let locked = try write(dir.appendingPathComponent("locked.bin"), 9)
            try write(dir.appendingPathComponent("open.bin"), 9)
            try FS.fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
            let result = await scan([dir])
            t.expect(result.groups.isEmpty && result.unreadable == 1, "arquivo sem permissão é contado, sem travar")
            t.expect((try? FileHash.full(dir)) == nil, "erro de leitura vira erro, não queda")

            let cancelled = Task { () -> Bool in
                withUnsafeCurrentTask { $0?.cancel() }
                return await DuplicateFinder().scan(roots: [dir]) == nil
            }
            t.expect(await cancelled.value, "busca cancelada não devolve resultado")
        }

        var raw = stat()
        raw.st_mode = S_IFREG
        t.expect(!FileStamp(raw).isDataless, "arquivo comum não é do iCloud")
        raw.st_flags = UInt32(SF_DATALESS)
        t.expect(FileStamp(raw).isDataless, "arquivo só no iCloud é reconhecido sem abrir")
    }

    private static func choosing(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            try write(dir.appendingPathComponent("x/new.bin"), 1, daysAgo: 1)
            try write(dir.appendingPathComponent("y/old.bin"), 1, daysAgo: 30)
            try write(dir.appendingPathComponent("y/mid.bin"), 1, daysAgo: 10)
            guard var g = await scan([dir]).groups.first else { return t.expect(false, "grupo encontrado") }
            func kept() -> [String] { g.files.filter(\.keep).map(\.url.lastPathComponent) }
            func marked() -> Set<String> { Set(g.removals.map(\.file.url.lastPathComponent)) }
            func id(_ name: String) -> FileIdentity { g.files.first { $0.url.lastPathComponent == name }!.id }

            t.equal(kept(), ["old.bin"], "por padrão fica a mais antiga")
            g.setCopiesSelected(true)
            t.equal(marked(), ["new.bin", "mid.bin"], "marcar cópias poupa a que fica")
            g.toggle(id("old.bin"))
            t.equal(marked(), ["new.bin", "mid.bin"], "a que fica não pode ser marcada")
            g.keep(id("mid.bin"))
            t.equal(kept(), ["mid.bin"], "escolher outra para ficar")
            t.equal(marked(), ["new.bin", "old.bin"], "a escolhida desmarca e troca de lugar com a anterior")
            g.apply(.newest)
            t.equal(kept(), ["new.bin"], "manter a mais nova")
            for file in g.files { g.toggle(file.id); g.keep(file.id); g.toggle(file.id); g.setCopiesSelected(true) }
            t.expect(kept().count == 1 && marked().count == 2, "qualquer sequência deixa exatamente uma")
            t.expect(g.removals.allSatisfy { $0.keeper.keep && $0.keeper.id != $0.file.id }, "toda remoção aponta para a cópia que fica")

            let y = FileWalk.canonical(dir.appendingPathComponent("y"))
            g.apply(.newest)
            let onlyY = g.filteringPaths(rule: .oldest) { FileWalk.isInside($0, y) }
            t.equal(names(onlyY), ["mid.bin", "old.bin"], "tirar a pasta tira os arquivos dela")
            t.equal(onlyY?.files.filter(\.keep).map(\.url.lastPathComponent), ["old.bin"], "se a que ficava saiu, outra fica")
            t.expect(onlyY?.removals.count == 1, "a nova que fica é desmarcada")
            t.expect(g.filteringPaths(rule: .oldest) { !FileWalk.isInside($0, y) } == nil, "grupo de um só some")
            t.expect(!FileWalk.isInside(URL(fileURLWithPath: "/a/bc"), URL(fileURLWithPath: "/a/b")), "nome parecido não é subpasta")
        }
    }

    private static func removing(_ t: CheckRun) async {
        typealias Reason = VerifiedRemovalResult.SkipReason
        /// Scans two copies, lets `sabotage` change the disk, then removes the
        /// marked one for good.
        func attempt(_ what: String, expect reason: Reason?, _ sabotage: (_ keeper: URL, _ copy: URL) throws -> Void) async {
            await t.withTempFolder { dir in
                try write(dir.appendingPathComponent("k/keeper.bin"), 1, daysAgo: 30)
                try write(dir.appendingPathComponent("c/copy.bin"), 1, daysAgo: 1)
                guard var g = await scan([dir]).groups.first else { return t.expect(false, "\(what): grupo encontrado") }
                g.setCopiesSelected(true)
                let removal = g.removals[0]
                try sabotage(removal.keeper.url, removal.file.url)
                let result = await VerifiedRemover().removeDuplicates(g.removals, permanently: true)
                t.equal(result.skipped.first?.reason, reason, "\(what): \(reason?.text ?? "remove")")
                t.equal(result.removed.count, reason == nil ? 1 : 0, "\(what): quantidade removida")
                if reason == nil || reason == .keeperMissing {
                    let survivor = reason == nil ? removal.keeper.url : removal.file.url
                    t.expect(FileStamp(survivor)?.size == 100_000, "\(what): sobra uma cópia")
                }
            }
        }
        await attempt("tudo igual", expect: nil) { _, _ in }
        await attempt("mantida apagada", expect: .keeperMissing) { keeper, _ in try FS.fm.removeItem(at: keeper) }
        await attempt("mantida alterada", expect: .keeperChanged) { keeper, _ in try write(keeper, 5, daysAgo: 30) }
        await attempt("mantida com outro tamanho", expect: .keeperChanged) { keeper, _ in try write(keeper, 1, count: 10, daysAgo: 30) }
        await attempt("mantida só com data nova", expect: nil) { keeper, _ in try write(keeper, 1, daysAgo: 0) }
        await attempt("marcada alterada", expect: .changed) { _, copy in try write(copy, 5, daysAgo: 0) }
        await attempt("marcada apagada", expect: .missing) { _, copy in try FS.fm.removeItem(at: copy) }
        await attempt("marcada virou pasta", expect: .changed) { _, copy in
            try FS.fm.removeItem(at: copy)
            try write(copy.appendingPathComponent("dentro.bin"), 1)
        }
        await attempt("mantida virou link da marcada", expect: .keeperChanged) { keeper, copy in
            try FS.fm.removeItem(at: keeper)
            try FS.fm.createSymbolicLink(at: keeper, withDestinationURL: copy)
        }
        await attempt("pasta da mantida virou link da outra", expect: .sameFileAsKeeper) { keeper, copy in
            let folder = keeper.deletingLastPathComponent()
            try FS.fm.moveItem(at: copy, to: copy.deletingLastPathComponent().appendingPathComponent("keeper.bin"))
            try FS.fm.removeItem(at: folder)
            try FS.fm.createSymbolicLink(at: folder, withDestinationURL: copy.deletingLastPathComponent())
            try FS.fm.linkItem(at: copy.deletingLastPathComponent().appendingPathComponent("keeper.bin"), to: copy)
        }
        await attempt("mantida sem permissão de leitura", expect: .unreadable) { keeper, _ in
            try FS.fm.setAttributes([.posixPermissions: 0], ofItemAtPath: keeper.path)
        }

        await t.withTempFolder { dir in
            for i in 0..<3 { try write(dir.appendingPathComponent("\(i).bin"), 1, daysAgo: Double(30 - i)) }
            guard var g = await scan([dir]).groups.first else { return t.expect(false, "grupo encontrado") }
            g.setCopiesSelected(true)
            let keeper = g.removals[0].keeper.url
            let result = await VerifiedRemover().removeDuplicates(g.removals, permanently: true) { step, _, _ in
                if step == 2 { try? Data(repeating: 6, count: 100_000).write(to: keeper) }
            }
            t.expect(result.removed.count == 1 && result.skipped.first?.reason == .keeperChanged, "mantida alterada no meio da remoção: para de confiar nela")
        }
    }

    private static func removalCancelled(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            for i in 0..<4 { try write(dir.appendingPathComponent("\(i).bin"), 1, daysAgo: Double(30 - i)) }
            guard var g = await scan([dir]).groups.first else { return t.expect(false, "grupo encontrado") }
            g.setCopiesSelected(true)
            let removals = g.removals
            let task = Task {
                await VerifiedRemover().removeDuplicates(removals, permanently: true) { step, _, _ in
                    if step == 2 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            let result = await task.value
            t.expect(result.cancelled && result.removed.count == 1 && result.skipped.isEmpty, "cancelar para a remoção e não conta como falha")
            t.equal(FS.children(of: dir).count, 3, "o resto fica no lugar")
        }
    }

    @MainActor
    private static func duplicatesScreen(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let one = dir.appendingPathComponent("one"), two = dir.appendingPathComponent("two")
            try write(one.appendingPathComponent("a.bin"), 1, daysAgo: 9)
            try write(two.appendingPathComponent("a.bin"), 1)
            try write(two.appendingPathComponent("b.bin"), 1)
            let model = DuplicatesViewModel()
            model.add([one, two, two])
            t.equal(model.folders.count, 2, "tela: pasta repetida não entra")

            model.startScan()
            model.stopScan()
            t.expect(!model.isScanning && model.needsScan, "tela: parar a busca libera a tela na hora")
            model.startScan()
            t.expect(await waitUntil { !model.isScanning } && model.groups.count == 1, "tela: dá para buscar de novo depois de parar")

            model.setCopiesSelected(true)
            model.remove(Array(model.removals.prefix(1)), permanently: true)
            t.expect(await waitUntil { !model.isRemoving } && model.groups.first?.files.count == 2, "tela: o removido sai da lista")
            model.removeFolder(FileWalk.canonical(two))
            t.expect(model.groups.isEmpty, "tela: tirar a pasta tira os arquivos dela")
        }
    }

    // MARK: - Grandes e Antigos

    private static func largeScanning(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            try write(dir.appendingPathComponent("big.zip"), 1, count: 300_000)
            try write(dir.appendingPathComponent("small.zip"), 1, count: 10_000)
            for i in 0..<3 { try write(dir.appendingPathComponent("Maq.utm/Data/\(i).img"), 1, count: 100_000) }
            try write(dir.appendingPathComponent("Library/cache.bin"), 1, count: 300_000)
            try write(dir.appendingPathComponent("docs/Library/mine.bin"), 1, count: 300_000)
            try FS.fm.linkItem(at: dir.appendingPathComponent("big.zip"), to: dir.appendingPathComponent("big-hard.zip"))

            let files = await LargeFilesScanner().scan(root: dir, minimumSize: 200_000) ?? []
            func found(_ files: [LargeFile]) -> Set<String> { Set(files.map(\.url.lastPathComponent)) }
            t.equal(files.count, 3, "grandes: hard link entra uma vez, pequenos e Biblioteca não entram")
            t.expect(found(files).isSuperset(of: ["Maq.utm", "mine.bin"]), "grandes: pacote aparece inteiro; outra pasta chamada Library não é a Biblioteca")
            let package = files.first { $0.kind == .package }
            t.expect((package?.size ?? 0) >= 300_000, "grandes: pacote soma o que tem dentro")

            let all = await LargeFilesScanner().scan(root: dir, minimumSize: 200_000, includeLibrary: true) ?? []
            t.equal(all.filter(\.inLibrary).map(\.url.lastPathComponent), ["cache.bin"], "grandes: a opção inclui a Biblioteca")

            let cancelled = Task { () -> Bool in
                withUnsafeCurrentTask { $0?.cancel() }
                return await LargeFilesScanner().scan(root: dir, minimumSize: 1) == nil
            }
            t.expect(await cancelled.value, "grandes: busca cancelada não devolve resultado")

            try write(dir.appendingPathComponent("docs/Library/mine.bin"), 2, count: 300_000, daysAgo: 0)
            let result = await VerifiedRemover().removeLargeFiles(files, permanently: true)
            t.equal(result.skipped.map(\.reason), [.changed], "grandes: arquivo que mudou desde a busca é pulado")
            t.expect(!FS.exists(dir.appendingPathComponent("Maq.utm")), "grandes: pacote sai inteiro")
        }
    }

    private static func largeFiltering(_ t: CheckRun) {
        let now = Date()
        func file(_ name: String, size: Int64 = 500, modified: Double, used: Double?, library: Bool = false) -> LargeFile {
            var raw = stat()
            raw.st_mode = S_IFREG
            raw.st_mtimespec.tv_sec = Int(now.timeIntervalSince1970 - modified * day)
            let url = URL(fileURLWithPath: "/x/\(name)")
            return LargeFile(url: url, size: size, stamp: FileStamp(raw), lastUsed: used.map { now.addingTimeInterval(-$0 * day) },
                             kind: FileKind.classify(url), inLibrary: library)
        }
        let files = [
            file("old-but-used.pdf", modified: 900, used: 2),
            file("never-opened.pdf", modified: 900, used: nil),
            file("unused.zip", modified: 900, used: 400),
            file("lib.zip", modified: 900, used: 400, library: true),
        ]
        func visible(_ filter: LargeFilesFilter) -> [String] { filter.visible(in: files, now: now).map(\.url.lastPathComponent) }
        t.equal(visible(.init(minimumSize: 1, age: .oneYear)), ["never-opened.pdf", "unused.zip"], "sem uso: último uso, com a modificação como reserva")
        t.equal(visible(.init(minimumSize: 1, age: .any, kind: .archive, includeLibrary: true)), ["unused.zip", "lib.zip"], "filtro por tipo e Biblioteca")
        t.equal(visible(.init(minimumSize: 501)), [], "filtro por tamanho")

        let scanned = LargeFilesFilter(minimumSize: 100)
        t.expect(!LargeFilesFilter(minimumSize: 200, age: .oneYear, kind: .audio).needsRescan(after: scanned), "filtro mais estreito não busca de novo")
        t.expect(LargeFilesFilter(minimumSize: 50).needsRescan(after: scanned), "mínimo menor busca de novo")
        t.expect(LargeFilesFilter(minimumSize: 100, includeLibrary: true).needsRescan(after: scanned), "incluir a Biblioteca busca de novo")
    }

    @MainActor
    private static func largeScreen(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let movie = try write(dir.appendingPathComponent("filme.mov"), 1, count: 3_000_000)
            let zip = try write(dir.appendingPathComponent("velho.zip"), 1, count: 3_000_000)
            let model = LargeFilesViewModel(root: dir)
            model.filter.minimumSize = 2_000_000
            model.scanIfNeeded()
            t.expect(await waitUntil { !model.isScanning } && model.visible.count == 2, "tela: lista os grandes")
            for file in model.files { model.toggle(file.id) }
            let shown = model.visible.filter(\.selected)

            model.filter.kind = .archive
            t.equal(model.visible.filter(\.selected).map(\.url.lastPathComponent), ["velho.zip"], "tela: marcado escondido pelo filtro não conta")
            model.remove(shown, permanently: true) // even if handed the hidden one
            t.expect(await waitUntil { !model.isRemoving }, "tela: remoção termina")
            t.expect(FS.exists(movie) && !FS.exists(zip), "tela: só o visível é removido")

            model.filter.kind = nil
            t.equal(model.visible.map(\.url.lastPathComponent), ["filme.mov"], "tela: o escondido continua na lista")
            model.filter.minimumSize = 1_000_000
            model.startScan()
            model.stopScan()
            t.expect(!model.isScanning && model.filter.minimumSize == 2_000_000 && model.files.count == 1, "tela: parar mantém a lista e volta o mínimo dela")
            model.startScan()
            t.expect(await waitUntil { !model.isScanning } && model.files.first?.selected == true, "tela: nova busca mantém a marcação do mesmo arquivo")
            try write(dir.appendingPathComponent("medio.zip"), 1, count: 1_500_000)
            model.filter.minimumSize = 1_000_000
            t.expect(await waitUntil { model.visible.count == 2 }, "tela: baixar o mínimo busca de novo sozinho")
        }
    }

    private static func wording(_ t: CheckRun) {
        let result = VerifiedRemovalResult(removed: [URL(fileURLWithPath: "/x/a")])
        let trashed = FileRemovalWording.result(result, size: 5000, reclaimable: 5000, permanently: false)
        t.expect(trashed.contains("na Lixeira") && !trashed.contains("liberado"), "Lixeira: não fala em espaço liberado")
        t.expect(FileRemovalWording.result(result, size: 5000, reclaimable: 5000, permanently: true).contains("liberados"), "apagar para sempre: fala do espaço liberado")
        t.expect(FileRemovalWording.confirmTitle(count: 3, permanently: true) != FileRemovalWording.confirmTitle(count: 3, permanently: false), "confirmações diferentes")
        let message = FileRemovalWording.confirmMessage(count: 3, size: 5_000_000, hardLinks: 0, permanently: true)
        t.expect(message.contains(ByteFormat.string(5_000_000)) && message.contains("não dá para recuperar"), "confirmação diz o tamanho e que não tem volta")
    }
}
