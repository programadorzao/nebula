import Foundation

/// The sentences Duplicados and Grandes e Antigos show before and after a
/// removal, in one place so neither ever calls space "freed" when the files
/// only went to the Trash.
enum FileRemovalWording {
    static func files(_ count: Int) -> String { count == 1 ? "1 arquivo" : "\(count) arquivos" }

    static func confirmTitle(count: Int, permanently: Bool) -> String {
        permanently ? "Apagar \(files(count)) para sempre?" : "Mover \(files(count)) para a Lixeira?"
    }

    static func confirmMessage(count: Int, size: Int64, hardLinks: Int, permanently: Bool) -> String {
        var text = "\(count == 1 ? "Tamanho" : "Tamanho total"): \(ByteFormat.string(size)). "
        text += permanently
            ? "Não passa pela Lixeira e não dá para recuperar depois."
            : "Dá para recuperar pela Lixeira. O espaço só volta quando você esvaziar."
        if hardLinks > 0 {
            text += "\n\(files(hardLinks)) com outro nome no disco (hard link): apagar não libera espaço."
        }
        return text
    }

    static func confirmButton(permanently: Bool) -> String {
        permanently ? "Apagar para sempre" : "Mover para a Lixeira"
    }

    /// `size` is what the removed files add up to; `reclaimable` leaves out
    /// the hard links. "Até" because copies made by the Finder may share
    /// their blocks on disk.
    static func result(_ result: VerifiedRemovalResult, size: Int64, reclaimable: Int64, permanently: Bool) -> String {
        let count = result.removed.count
        var parts: [String] = []
        if count == 0 {
            parts.append("Nenhum arquivo foi removido.")
        } else if permanently {
            parts.append("\(files(count)) \(count == 1 ? "apagado" : "apagados") para sempre (\(ByteFormat.string(size))).")
            parts.append(reclaimable > 0 ? "Até \(ByteFormat.string(reclaimable)) liberados." : "Nenhum espaço foi liberado: havia outro nome para o mesmo arquivo.")
        } else {
            parts.append("\(files(count)) na Lixeira (\(ByteFormat.string(size))). O espaço só volta quando você esvaziar a Lixeira.")
        }
        if result.cancelled { parts.append("Você cancelou antes do fim; o resto não foi mexido.") }
        var text = parts.joined(separator: " ")
        if !result.skipped.isEmpty {
            text += "\n\n\(files(result.skipped.count)) \(result.skipped.count == 1 ? "não foi removido" : "não foram removidos"):\n"
            text += result.skipped.prefix(5).map { "• \($0.url.lastPathComponent): \($0.reason.text)" }.joined(separator: "\n")
            if result.skipped.count > 5 { text += "\n• e mais \(result.skipped.count - 5)" }
        }
        return text
    }
}
