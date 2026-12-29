import Foundation

/// The sentences Duplicados and Grandes e Antigos show before and after a
/// removal, in one place so neither ever calls space "freed" when the files
/// only went to the Trash.
enum FileRemovalWording {
    static func files(_ count: Int) -> String { count == 1 ? L("1 arquivo") : L("\(count) arquivos") }

    static func confirmTitle(count: Int, permanently: Bool) -> String {
        permanently ? L("Apagar \(files(count)) para sempre?") : L("Mover \(files(count)) para a Lixeira?")
    }

    static func confirmMessage(count: Int, size: Int64, hardLinks: Int, permanently: Bool) -> String {
        var text = "\(count == 1 ? L("Tamanho") : L("Tamanho total")): \(ByteFormat.string(size)). "
        text += permanently
            ? L("Não passa pela Lixeira e não dá para recuperar depois.")
            : L("Dá para recuperar pela Lixeira. O espaço só volta quando você esvaziar.")
        if hardLinks > 0 {
            text += L("\n\(files(hardLinks)) com outro nome no disco (hard link): apagar não libera espaço.")
        }
        return text
    }

    static func confirmButton(permanently: Bool) -> String {
        permanently ? L("Apagar para sempre") : L("Mover para a Lixeira")
    }

    /// `size` is what the removed files add up to; `reclaimable` leaves out
    /// the hard links. "Até" because copies made by the Finder may share
    /// their blocks on disk.
    static func result(_ result: VerifiedRemovalResult, size: Int64, reclaimable: Int64, permanently: Bool) -> String {
        let count = result.removed.count
        var parts: [String] = []
        if count == 0 {
            parts.append(L("Nenhum arquivo foi removido."))
        } else if permanently {
            parts.append(L("\(files(count)) \(count == 1 ? L("apagado") : L("apagados")) para sempre (\(ByteFormat.string(size)))."))
            parts.append(reclaimable > 0 ? L("Até \(ByteFormat.string(reclaimable)) liberados.") : L("Nenhum espaço foi liberado: havia outro nome para o mesmo arquivo."))
        } else {
            parts.append(L("\(files(count)) na Lixeira (\(ByteFormat.string(size))). O espaço só volta quando você esvaziar a Lixeira."))
        }
        if result.cancelled { parts.append(L("Você cancelou antes do fim; o resto não foi mexido.")) }
        var text = parts.joined(separator: " ")
        if !result.skipped.isEmpty {
            text += "\n\n\(files(result.skipped.count)) \(result.skipped.count == 1 ? L("não foi removido") : L("não foram removidos")):\n"
            text += result.skipped.prefix(5).map { "• \($0.url.lastPathComponent): \($0.reason.text)" }.joined(separator: "\n")
            if result.skipped.count > 5 { text += L("\n• e mais \(result.skipped.count - 5)") }
        }
        return text
    }
}
