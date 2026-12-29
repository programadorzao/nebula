import Foundation

enum LanguageChecks {
    static func run(_ t: CheckRun) async {
        defer { Language.current = .portuguese }
        lookup(t)
        sentences(t)
        tables(t)
        source(t)
    }

    private static func lookup(_ t: CheckRun) {
        t.equal(Language.match(["pt-BR", "en-US"]), .portuguese, "Mac em português")
        t.equal(Language.match(["pt-PT"]), .portuguese, "português de Portugal também")
        t.equal(Language.match(["en-BR", "pt-BR"]), .english, "só o primeiro idioma conta")
        t.equal(Language.match(["fr-FR"]), .english, "outro idioma usa inglês")
        t.expect(Language.match(nil) == nil && Language.match([String]()) == nil, "sem escolha não decide")

        t.equal(LocalText.fill("{} de {}", ["1", "2"]), "1 de 2", "valores na ordem")
        t.equal(LocalText.fill("{2} de {1}", ["1", "2"]), "2 de 1", "valores em outra ordem")
        t.equal(LocalText.fill("{} e {}", ["{}", "a{1}b"]), "{} e a{1}b", "chaves num nome de arquivo não confundem")
        t.equal(LocalText.fill("sem valor {}", []), "sem valor {}", "texto sem valor fica igual")
        let name = "Notas"
        t.equal(LocalText("Mover \(name) para a Lixeira").string(in: .portuguese), "Mover Notas para a Lixeira", "português é o próprio texto")
        t.equal(LocalText("Mover \(name) para a Lixeira").string(in: .english), "Move Notas to the Trash", "inglês com o nome no lugar")
        t.equal(LocalText("um texto que não existe").string(in: .english), "um texto que não existe", "sem tradução, mostra o original")
        t.equal(LocalText("Desligar").string(in: .english), "Turn off", "desligar uma opção")
        t.equal(LocalText("Desligar").string(in: .english, context: "agenda"), "Shut down", "desligar o Mac")
    }

    /// Sentences put together from pieces, where a translation goes wrong
    /// without any text missing.
    private static func sentences(_ t: CheckRun) {
        Language.current = .english
        t.equal(Weekday.friday.titleInSentence, "Friday", "dia da semana com maiúscula")
        t.equal(Weekday.allCases.map(\.shortTitle).joined(), "MTWTFSS", "iniciais da semana")
        t.equal(PowerEventKind.shutdown.title, "Shut down", "agendamento desliga o Mac")
        t.equal(FileRemovalWording.files(1), "1 file", "singular")
        t.equal(FileRemovalWording.files(3), "3 files", "plural")
        t.equal(LockPlan.title([.keyboard, .screen]), "Keyboard + Screen locked", "título do bloqueio")
        t.equal(LoginItem.problem(wanted: true, state: .off, failure: nil), "macOS didn't allow turning on this.", "verbo no meio da frase")
        var scan = DuplicateScan()
        scan.skippedFolders = 1
        scan.onlyInCloud = 2
        t.equal(scan.skippedSummary, "Left out: 1 project package or folder, 2 only in iCloud.", "ordem trocada")
        t.expect(ByteFormat.string(1_500_000).hasSuffix("MB"), "tamanho em inglês")
        t.equal(ByteFormat.string(0), "Zero kB", "zero em inglês")
        Language.current = .portuguese
        t.equal(Weekday.allCases.map(\.shortTitle).joined(), "STQQSSD", "iniciais em português")
        t.equal(Weekday.friday.titleInSentence, "sexta", "e minúscula no meio da frase")
    }

    private static func tables(_ t: CheckRun) {
        for language in Language.allCases {
            guard let table = language.table else { continue }
            t.expect(table.filter { $0.value.trimmingCharacters(in: .whitespaces).isEmpty }.isEmpty, "\(language.name): nenhuma tradução vazia")
            let wrongValues = table.filter { values(in: $0.key) != values(in: $0.value) }.keys.sorted()
            t.expect(wrongValues.isEmpty, "\(language.name): os mesmos valores nos dois idiomas \(wrongValues)")
            let edges = table.filter { edge($0.key) != edge($0.value) }.keys.sorted()
            t.expect(edges.isEmpty, "\(language.name): os mesmos espaços nas pontas \(edges)")
            // The names of the holidays are the only accents English may keep.
            let left = table.filter { $0.value.range(of: "[ãõçáéíóúâêô]", options: .regularExpression) != nil }.keys.sorted()
            t.expect(language != .english || left.isEmpty, "\(language.name): nada ficou em português \(left)")
        }
    }

    private static func values(in text: String) -> Int { text.matches(of: #/\{\d*\}/#).count }
    private static func edge(_ text: String) -> [Bool] { [text.hasPrefix(" "), text.hasSuffix(" ")] }

    /// Reads the code itself: every text has to go through `L` and be in
    /// every table, and no table keeps a text that is gone.
    private static func source(_ t: CheckRun) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let widgets = root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Widgets")
        let files = [root, widgets].flatMap { folder in
            (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        }.filter { $0.pathExtension == "swift" && !$0.path.contains("/Checks/") && !$0.path.contains("/Language/") && $0.lastPathComponent != "SelfTest.swift" }
        guard files.count > 50 else { return print("  (sem o código-fonte aqui: não dá para procurar textos)") }

        var used: Set<String> = [], loose: [String] = []
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for literal in SourceTexts.literals(in: text) {
                if literal.isLocal { used.insert(literal.context.map { "\(literal.key)#\($0)" } ?? literal.key) }
                else if SourceTexts.looksPortuguese(literal.key) { loose.append("\(file.lastPathComponent):\(literal.line) \(literal.key)") }
            }
        }
        t.expect(used.count > 500, "achou os textos no código (\(used.count))")
        t.expect(loose.isEmpty, "todo texto passa por L(…) \(loose)")
        for language in Language.allCases {
            guard let table = language.table else { continue }
            let missing = used.subtracting(table.keys).sorted(), gone = Set(table.keys).subtracting(used).sorted()
            t.expect(missing.isEmpty, "\(language.name): nada sem tradução \(missing)")
            t.expect(gone.isEmpty, "\(language.name): nenhuma tradução sobrando \(gone)")
        }
    }
}

/// Just enough of Swift's grammar to find the string literals of a file,
/// including the ones inside interpolations.
enum SourceTexts {
    struct Literal {
        var key = ""
        var line = 0
        var isLocal = false
        var context: String?
    }

    static func literals(in source: String) -> [Literal] {
        var reader = Reader(text: Array(source))
        reader.code(untilParenthesis: false)
        return reader.found
    }

    /// Accents, or a common word that English doesn't have.
    static func looksPortuguese(_ key: String) -> Bool {
        guard !key.contains("://"), !key.contains("/dev/null"), !key.hasPrefix("do shell script"), key != "Nebula: contagem para dormir", key != "Nebula: Manter acordado" else { return false }
        return key.range(of: "[ãõçáéíóúâêôà]", options: [.regularExpression, .caseInsensitive]) != nil
            || key.range(of: #"(^|\s)(de|do|da|em|e|ou|para|por|com|sem|não|um|uma|na|no|que)(\s|$)"#, options: .regularExpression) != nil
    }

    private struct Reader {
        let text: [Character]
        var i = 0, line = 1
        var found: [Literal] = []

        init(text: [Character]) { self.text = text }

        func at(_ piece: String) -> Bool {
            let piece = Array(piece)
            return i + piece.count <= text.count && Array(text[i..<i + piece.count]) == piece
        }

        mutating func step(_ count: Int = 1) {
            for _ in 0..<count where i < text.count {
                if text[i] == "\n" { line += 1 }
                i += 1
            }
        }

        mutating func code(untilParenthesis: Bool) {
            var depth = 0
            while i < text.count {
                if at("//") { while i < text.count, text[i] != "\n" { step() }; continue }
                if at("/*") { while i < text.count, !at("*/") { step() }; step(2); continue }
                if at("#\"") { step(2); while i < text.count, !at("\"#") { step() }; step(2); continue }
                if text[i] == "\"" { literal(at("\"\"\"") ? "\"\"\"" : "\""); continue }
                if untilParenthesis {
                    if text[i] == "(" { depth += 1 }
                    if text[i] == ")" { if depth == 0 { return }; depth -= 1 }
                }
                step()
            }
        }

        mutating func literal(_ quote: String) {
            var result = Literal(line: line)
            result.isLocal = i >= 2 && text[i - 1] == "(" && text[i - 2] == "L" && (i < 3 || !(text[i - 3].isLetter || text[i - 3].isNumber))
            step(quote.count)
            while i < text.count, !at(quote) {
                if at("\\(") {
                    step(2); code(untilParenthesis: true); step()
                    result.key += "{}"
                } else if text[i] == "\\" {
                    result.key += ["n": "\n", "\"": "\"", "\\": "\\"][String(text[i + 1])] ?? "\\\(text[i + 1])"
                    step(2)
                } else {
                    result.key.append(text[i]); step()
                }
            }
            step(quote.count)
            if at(", in: \"") {
                var j = i + 7
                while j < text.count, text[j] != "\"" { j += 1 }
                result.context = String(text[(i + 7)..<j])
            }
            // Scripts and property lists.
            if quote.count == 1 { found.append(result) }
        }
    }
}
