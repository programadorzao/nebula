import Foundation

/// Checks for: lupa, lixeira e discos. Run with `Nebula --check space`.
enum SpaceChecks {
    static func run(_ t: CheckRun) async {
        protection(t)
        diskSpace(t)
        pathTree(t)
        ejectTexts(t)
        await leftovers(t)
        await trash(t)
        await restore(t)
        await cacheCorrection(t)
        await store(t)
        await oldGeneration(t)
    }

    // MARK: - Fixtures

    @discardableResult
    private static func write(_ bytes: Int, to url: URL) throws -> URL {
        try FS.fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: bytes).write(to: url)
        return url
    }

    /// The folder as the disk walks report it ("/private/var/…", not "/var/…").
    private static func real(_ dir: URL) -> URL {
        guard let path = realpath(dir.path, nil) else { return dir }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    // MARK: - Lupa: what can't be trashed

    private static func protection(_ t: CheckRun) {
        func reason(_ path: String, insidePackage: Bool = false) -> String? {
            TrashProtection.reason(path: path, home: "/Users/ana", appBundle: "/Applications/Nebula.app", insidePackage: insidePackage)
        }
        let protected = [
            "/", "/Users", "/Applications", "/Library", "/opt", "/Volumes/Backup",
            "/System/Library", "/usr/local/bin", "/private/var/db", "/opt/homebrew/bin/git", "/Library/Apple/x",
            "/Library/LaunchDaemons", "/Library/LaunchDaemons/com.x.plist", "/Library/LaunchAgents/com.x.plist",
            "/Library/Nebula", "/Library/Nebula/power.sh", "/Library/Keychains/System.keychain",
            "/Users/ana", "/Users/bia", "/Applications/Nebula.app", "/Applications/Nebula.app/Contents/MacOS",
            "/Users/ana/.ssh", "/Users/ana/.ssh/id_ed25519", "/Users/ana/.SSH", "/Users/bia/.ssh/id_rsa",
            "/Users/ana/.gnupg", "/Users/ana/.aws/credentials", "/Users/ana/.config", "/Users/ana/.config/gh/hosts.yml",
            "/Users/ana/.kube/config", "/Users/ana/Library/Keychains/login.keychain-db", "/Users/ana/Projetos/ci.keychain",
            "/Users/ana/Desktop", "/Users/ana/Documents", "/Users/ana/Downloads", "/Users/ana/Library",
            "/Users/ana/Movies", "/Users/ana/Music", "/Users/ana/Pictures", "/Users/ana/Public",
            "/Users/ana/.Trash", "/Users/ana/.Trash/velho.zip", "/Volumes/Backup/.Trashes/501/x",
            "/Applications/Xcode.app/Contents/Developer", "/Users/ana/Pictures/Fotos.photoslibrary/originals",
        ]
        for path in protected { t.expect(reason(path) != nil, "protegido: \(path)") }

        let allowed = [
            "/Users/ana/Downloads/filme.mkv", "/Users/ana/Library/Caches/com.x", "/Users/ana/.npm", "/Users/ana/.sshold",
            "/Users/ana/.configuracao", "/Applications/Outro.app", "/Users/ana/Pictures/Fotos.photoslibrary",
            "/Users/ana/Projetos/Desktop", "/Library/Caches/x", "/Library/NebulaVelho/x", "/Volumes/Backup/fotos",
            "/usrlocal/x",
        ]
        for path in allowed { t.equal(reason(path), nil, "liberado: \(path)") }

        t.expect(reason("/Users/ana/Projeto.xyz/parte", insidePackage: true) != nil, "dentro de um pacote que só o macOS reconhece")
        t.expect(TrashProtection.reason(path: "/Users/ana/dist", home: "/Users/ana", appBundle: "/Users/ana/dist/Nebula.app") != nil,
                 "pasta que contém o próprio Nebula")
        var node = LensNode(url: URL(fileURLWithPath: "/Users/ana/x"), size: 1, isDirectory: true)
        t.expect(node.canTrash, "item comum pode ir para a Lixeira")
        node.title = "Sistema"
        t.expect(!node.canTrash, "linha sintética não pode")
    }

    // MARK: - Discos

    private static func diskSpace(_ t: CheckRun) {
        let internalDisk = DiskSpace(total: 500, freeNow: 100, forImportantUse: 150)
        t.equal(internalDisk.free, 150, "livre inclui o liberável")
        t.equal(internalDisk.purgeable, 50, "liberável é a diferença")
        t.equal(internalDisk.used, 350, "usado é o total menos o livre")
        t.equal(internalDisk.usedFraction, 0.7, "a barra mostra o usado")
        let exFAT = DiskSpace(total: 500, freeNow: 400, forImportantUse: 0)
        t.equal(exFAT.free, 400, "disco sem essa conta (vem 0) usa o livre simples")
        t.equal(exFAT.purgeable, 0, "e não mostra liberável")
        t.equal(DiskSpace(total: 0, freeNow: 0, forImportantUse: nil).usedFraction, 0, "disco sem tamanho não divide por zero")
        t.expect(DiskSpace.read(URL(fileURLWithPath: "/")) != nil, "lê o disco de inicialização")
    }

    private static func ejectTexts(_ t: CheckRun) {
        let output = "p437\ncsleep\nfcwd\np512\ncGoogle Chrome\nf12\nf13\n"
        t.equal(DisksScanner.parseLsof(output).map { "\($0.pid) \($0.command)" }, ["437 sleep", "512 Google Chrome"], "lê a saída do lsof")
        t.equal(DisksScanner.parseLsof("").count, 0, "lsof sem saída")
        let busy = NSError(domain: NSOSStatusErrorDomain, code: -47)
        t.expect(DisksScanner.ejectFailure(busy, users: ["Prévia"]).contains("Prévia"), "disco ocupado diz por quem")
        t.expect(!DisksScanner.ejectFailure(busy, users: []).contains("-47"), "disco ocupado sem nome não mostra código")
        t.equal(DisksScanner.wholeDisk("/dev/disk12s3s1"), "disk12", "disco físico de uma partição")
        t.equal(DisksScanner.wholeDisk("//nas/fotos"), nil, "disco de rede não tem partição")
    }

    private static func leftovers(_ t: CheckRun) async {
        await t.withTempFolder { temp in
            let dir = real(temp)
            let magic = Data([0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00])
            try write(10, to: dir.appendingPathComponent("foto.jpg"))
            try write(100, to: dir.appendingPathComponent(".DS_Store"))
            try write(100, to: dir.appendingPathComponent("sub/.DS_Store"))
            try magic.write(to: dir.appendingPathComponent("._foto.jpg"))
            try magic.write(to: dir.appendingPathComponent("sub/._orfao"))
            // Must stay:
            try write(50, to: dir.appendingPathComponent("._anotacoes.txt"))
            try Data([0x00]).write(to: dir.appendingPathComponent("._curto"))
            try magic.write(to: dir.appendingPathComponent("sem-prefixo"))
            try FS.fm.createDirectory(at: dir.appendingPathComponent("._pasta"), withIntermediateDirectories: true)
            try write(100, to: dir.appendingPathComponent(".Trashes/501/.DS_Store"))
            try write(100, to: dir.appendingPathComponent(".Spotlight-V100/.DS_Store"))
            try write(100, to: dir.appendingPathComponent("Backups.backupdb/.DS_Store"))
            try write(100, to: dir.appendingPathComponent("Jogo.app/Contents/.DS_Store"))
            try FS.fm.createSymbolicLink(at: dir.appendingPathComponent("._link"), withDestinationURL: dir.appendingPathComponent("._foto.jpg"))

            let found = DiskLeftovers.find(on: dir)
            t.equal((found?.files ?? []).map { String($0.path.dropFirst(dir.path.count + 1)) }.sorted(),
                    ["._foto.jpg", ".DS_Store", "sub/._orfao", "sub/.DS_Store"].sorted(), "acha só .DS_Store e AppleDouble de verdade")
            t.expect((found?.size ?? 0) > 0, "soma o tamanho")
            t.equal(found?.files.prefix(2).allSatisfy { $0.lastPathComponent.hasPrefix("._") }, true, "os ._ vêm antes")

            let cancelled = await Task { () -> Bool in
                withUnsafeCurrentTask { $0?.cancel() }
                return DiskLeftovers.find(on: dir) == nil
            }.value
            t.expect(cancelled, "busca cancelada não devolve resultado parcial")

            let result = await FileRemover().deletePermanently((found?.files ?? []).filter(DiskLeftovers.isLeftover))
            t.equal(result.succeeded.count, 4, "apaga os quatro")
            t.expect(FS.exists(dir.appendingPathComponent("foto.jpg")) && FS.exists(dir.appendingPathComponent("._anotacoes.txt")),
                     "arquivos do usuário continuam lá")
        }
    }

    // MARK: - Lixeira

    private static func trash(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let own = dir.appendingPathComponent("Trash"), external = dir.appendingPathComponent("Disco/.Trashes/501")
            try write(8192, to: own.appendingPathComponent("visivel.txt"))
            try write(8192, to: own.appendingPathComponent(".oculto"))
            try write(8192, to: own.appendingPathComponent("pasta/.dentro-oculto"))
            try write(8192, to: own.appendingPathComponent(".DS_Store"))
            try write(8192, to: external.appendingPathComponent("do-disco.txt"))
            try FS.fm.createSymbolicLink(at: own.appendingPathComponent("atalho"), withDestinationURL: dir)
            let missing = dir.appendingPathComponent("NuncaUsada")

            let manager = TrashManager(locations: [
                TrashLocation(folder: own), TrashLocation(folder: external, diskName: "Disco"), TrashLocation(folder: missing, diskName: "Outro"),
            ])
            let info = await manager.scan()
            func item(_ name: String) -> TrashItem? { info.items.first { $0.url.lastPathComponent == name } }
            t.equal(Set(info.items.map(\.url.lastPathComponent)), ["visivel.txt", ".oculto", "pasta", "atalho", "do-disco.txt"],
                    "lista ocultos e discos externos, menos .DS_Store")
            t.expect((item("pasta")?.size ?? 0) >= 8192, "conta ocultos dentro de pastas")
            t.expect((item("atalho")?.size ?? .max) < 8192, "atalho não conta o que está do outro lado")
            t.equal(item("do-disco.txt")?.diskName, "Disco", "diz de que disco é")
            t.equal(info.totalSize, info.items.reduce(0) { $0 + $1.size }, "total é a soma da lista")
            t.expect(info.hasAccess && info.unreadableDisks.isEmpty, "lixeira nunca usada não é falta de acesso")

            // A locked file: the reason has to say so, the rest still goes.
            let locked = own.appendingPathComponent("visivel.txt")
            try FS.fm.setAttributes([.immutable: true], ofItemAtPath: locked.path)
            let result = await FileRemover().deletePermanently([locked, own.appendingPathComponent(".oculto")])
            let reason = result.failures.first.map { RemovalReason.text($0.error, url: $0.url) }
            try FS.fm.setAttributes([.immutable: false], ofItemAtPath: locked.path)
            t.expect(reason?.contains("bloqueado") ?? false, "motivo da falha: bloqueado")
            t.equal(result.succeeded.count, 1, "um item que falha não segura os outros")
            let summary = await TrashViewModel.summary(result, sizes: [:])
            t.expect(summary.contains("1 item apagado") && summary.contains("não pôde"), "resumo conta certos e falhas")
        }
    }

    private static func restore(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let trash = dir.appendingPathComponent("Trash"), target = dir.appendingPathComponent("Destino")
            try write(5, to: trash.appendingPathComponent("foto.jpg"))
            try write(5, to: trash.appendingPathComponent("novo.txt"))
            try write(99, to: target.appendingPathComponent("foto.jpg"))
            try write(99, to: target.appendingPathComponent("foto 2.jpg"))
            let manager = TrashManager(locations: [TrashLocation(folder: trash)])
            func item(_ name: String) -> TrashItem { TrashItem(url: trash.appendingPathComponent(name), size: 5) }

            let first = try await manager.restore(item("foto.jpg"), to: target)
            t.equal(first.lastPathComponent, "foto 3.jpg", "nome ocupado ganha um número")
            t.equal(try Data(contentsOf: target.appendingPathComponent("foto.jpg")).count, 99, "o arquivo que já estava lá não muda")
            t.equal(try Data(contentsOf: first).count, 5, "o restaurado chega inteiro")
            t.expect(!FS.exists(trash.appendingPathComponent("foto.jpg")), "e sai da Lixeira")
            let second = try await manager.restore(item("novo.txt"), to: target)
            t.equal(second.lastPathComponent, "novo.txt", "nome livre fica igual")

            try write(5, to: trash.appendingPathComponent("x"))
            let refused = (try? await manager.restore(item("x"), to: trash)) == nil
            t.expect(refused && FS.exists(trash.appendingPathComponent("x")), "não restaura para dentro da Lixeira")
        }
    }

    // MARK: - Lupa: sizes after a removal

    private static func pathTree(_ t: CheckRun) {
        t.equal(PathTree.parents(of: "/a/b/c"), ["/a/b", "/a", "/"], "pastas acima")
        t.equal(PathTree.parents(of: "/"), [], "nada acima de /")
        t.expect(PathTree.contains("/a", "/a/b") && !PathTree.contains("/a", "/ab"), "nome parecido não é dentro")
        t.equal(Set(PathTree.outermost(["/a", "/a/b", "/c/d", "/ab"])), ["/a", "/c/d", "/ab"], "só os de fora")
    }

    private static func cacheCorrection(_ t: CheckRun) async {
        let cache = SizeCache()
        cache.store(["/a": 100, "/a/b": 60, "/a/b/c": 20, "/a/bc": 5])
        cache.remove(["/a/b": 60])
        cache.purge(inside: ["/a/b"])
        t.equal(cache.size(of: "/a"), 40, "tamanho conhecido sai da pasta de cima")
        t.equal(cache.size(of: "/a/b/c"), nil, "o que estava dentro some")
        t.equal(cache.size(of: "/a/bc"), 5, "vizinho de nome parecido fica")
        t.equal(cache.changes(since: 0, inside: "/a"), ["/a/b"], "mudança fica anotada para medições em andamento")

        await t.withTempFolder { dir in
            let root = real(dir)
            try write(40_960, to: root.appendingPathComponent("um/dois/grande"))
            try write(8192, to: root.appendingPathComponent("um/dois/.oculto"))
            try write(8192, to: root.appendingPathComponent("um/outro"))
            let cache = SizeCache()
            let before = LensScanner.size(of: root, cache: cache) ?? 0
            t.expect(before >= 57_344, "conta ocultos")

            // Removed by another screen, size unknown.
            let file = root.appendingPathComponent("um/dois/grande")
            try FS.fm.removeItem(at: file)
            cache.remove([file.path: nil])
            t.equal(cache.size(of: root.path), before, "sem saber o tamanho, espera a recontagem")
            cache.recount(around: [file.path])
            for folder in ["", "um", "um/dois"] {
                let url = folder.isEmpty ? root : root.appendingPathComponent(folder)
                t.equal(cache.size(of: url.path), LensScanner.measure(url), "recontagem acerta \(folder.isEmpty ? "a raiz" : folder)")
            }
        }
    }

    @MainActor
    private static func store(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let root = real(dir), home = root.appendingPathComponent("casa")
            let trash = home.appendingPathComponent(".Trash")
            try write(40_960, to: home.appendingPathComponent("a/x"))
            try write(8192, to: home.appendingPathComponent("a/y"))
            try write(16_384, to: home.appendingPathComponent("b/z"))
            try write(4096, to: trash.appendingPathComponent("velho"))
            let store = LensStore(trashFolder: trash)
            @MainActor func size(_ name: String, in folder: URL) -> Int64? { store.levels[folder.path]?.nodes.first { $0.name == name }?.size }

            for folder in [root, home, home.appendingPathComponent("a")] { store.measure(folder) }
            await store.waitUntilIdle()
            let before = size("casa", in: root) ?? 0
            t.equal(before, LensScanner.measure(home), "mede a pasta")
            t.equal(store.levels[home.path]?.pending, 0, "termina de medir")

            // Deleted elsewhere: arrives through the notification.
            let y = home.appendingPathComponent("a/y"), ySize = LensScanner.measure(y)
            _ = await FileRemover().deletePermanently([y])
            t.equal(size("y", in: home.appendingPathComponent("a")), nil, "o item some da lista na hora")
            t.equal(size("casa", in: root), before - ySize, "e o tamanho de cima diminui na hora")
            await store.waitUntilIdle()
            t.equal(size("casa", in: root), LensScanner.measure(home), "e continua certo depois")

            // Trashed (moved here by hand, not to the real Trash).
            let x = home.appendingPathComponent("a/x"), whole = size("casa", in: root)
            try FS.fm.moveItem(at: x, to: trash.appendingPathComponent("x"))
            FileRemover.announce(BulkRemovalResult(succeeded: [x]))
            await store.waitUntilIdle()
            t.equal(store.trashSize, LensScanner.measure(trash), "Na Lixeira mostra o que entrou")
            t.equal(size("casa", in: root), whole, "ir para a Lixeira não encolhe a pasta pessoal")
            t.equal(size(".Trash", in: home), store.trashSize, "a pasta da Lixeira cresce")
            t.equal(size("a", in: home), LensScanner.measure(home.appendingPathComponent("a")), "a pasta de origem encolhe")

            // Restored.
            try FS.fm.moveItem(at: trash.appendingPathComponent("x"), to: home.appendingPathComponent("b/x"))
            FileRemover.announce(BulkRemovalResult(succeeded: [trash.appendingPathComponent("x")]))
            store.contentsChanged(at: home.appendingPathComponent("b/x"))
            await store.waitUntilIdle()
            t.equal(size("b", in: home), LensScanner.measure(home.appendingPathComponent("b")), "restaurar faz o destino crescer")
            t.equal(size("casa", in: root), whole, "e a pasta pessoal fica igual")

            // A whole folder with an open level inside.
            _ = await FileRemover().deletePermanently([home.appendingPathComponent("a")])
            t.expect(store.levels[home.appendingPathComponent("a").path] == nil, "nível de uma pasta removida é esquecido")
            await store.waitUntilIdle()
        }
    }

    @MainActor
    private static func oldGeneration(_ t: CheckRun) async {
        await t.withTempFolder { dir in
            let root = real(dir)
            try write(8192, to: root.appendingPathComponent("p/x"))
            let key = root.path, folder = root.appendingPathComponent("p")
            let store = LensStore(trashFolder: root.appendingPathComponent("nenhuma"))
            store.measure(root)
            let old = store.generation, oldCache = store.cache
            // "Medir de novo" with the first one still running.
            store.restart(root)
            t.expect(store.generation != old && store.cache !== oldCache, "medir de novo começa do zero")
            let fake = LensNode(url: folder, size: 999, isDirectory: true)
            t.expect(!store.show([fake], at: key, since: 0, generation: old), "lista antiga é descartada")
            await store.waitUntilIdle()
            t.expect(!store.apply([folder.path: 999], at: key, generation: old), "tamanho antigo é descartado")
            oldCache.store([folder.path: 999])
            t.equal(store.levels[key]?.nodes.map(\.size), [LensScanner.measure(folder)], "fica só o resultado novo")

            // A listing read before a removal and delivered after it.
            let mark = store.cache.mark
            _ = await FileRemover().deletePermanently([folder])
            store.show([fake], at: key, since: mark, generation: store.generation)
            t.equal(store.levels[key]?.nodes.count, 0, "item removido no meio não volta para a lista")
            await store.waitUntilIdle()
        }
    }
}
