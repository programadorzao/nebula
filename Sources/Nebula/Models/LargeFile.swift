import Foundation
import UniformTypeIdentifiers

struct LargeFile: Identifiable, Hashable {
    let url: URL
    /// Space on disk; for a package, of everything inside it.
    let size: Int64
    let stamp: FileStamp
    let lastUsed: Date?
    let kind: FileKind
    let inLibrary: Bool
    var selected = false

    var id: String { url.path }
    var modified: Date { stamp.modified }
    /// What "sem uso" is measured by: last opened, or last modified when macOS
    /// has no record of it being opened.
    var lastActivity: Date { lastUsed ?? modified }
    /// Another name for the same data exists: removing this one frees nothing.
    var isHardLinked: Bool { !stamp.isDirectory && stamp.linkCount > 1 }
    var reclaimable: Int64 { isHardLinked ? 0 : size }

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.stamp == b.stamp && a.size == b.size && a.selected == b.selected
    }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// The filters of the screen. What doesn't pass isn't shown, counted or removed.
struct LargeFilesFilter: Equatable {
    var minimumSize: Int64
    var age: LargeFileAgeFilter = .any
    var kind: FileKind?
    var includeLibrary = false

    func matches(_ file: LargeFile, now: Date = Date()) -> Bool {
        if file.size < minimumSize { return false }
        if file.inLibrary && !includeLibrary { return false }
        if let kind, file.kind != kind { return false }
        if let cutoff = age.cutoff(from: now), file.lastActivity > cutoff { return false }
        return true
    }

    func visible(in files: [LargeFile], now: Date = Date()) -> [LargeFile] {
        files.filter { matches($0, now: now) }
    }

    /// Asks for files the scan made with `scanned` did not collect.
    func needsRescan(after scanned: LargeFilesFilter) -> Bool {
        minimumSize < scanned.minimumSize || (includeLibrary && !scanned.includeLibrary)
    }
}

enum FileKind: String, CaseIterable, Identifiable {
    case image, video, audio, archive, document, package, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .image: return L("Imagem")
        case .video: return L("Vídeo")
        case .audio: return L("Áudio")
        case .archive: return L("Arquivo compactado")
        case .document: return L("Documento")
        case .package: return L("App ou pacote")
        case .other: return L("Outro")
        }
    }

    static func classify(_ url: URL) -> FileKind {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return .other }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .archive) || type.conforms(to: .zip) || type.conforms(to: .diskImage) { return .archive }
        if type.conforms(to: .text) || type.conforms(to: .pdf) || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) { return .document }
        return .other
    }
}

enum LargeFileAgeFilter: String, CaseIterable, Identifiable {
    case any, threeMonths, sixMonths, oneYear
    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return L("Qualquer idade")
        case .threeMonths: return L("90 dias sem uso")
        case .sixMonths: return L("6 meses sem uso")
        case .oneYear: return L("1 ano sem uso")
        }
    }

    func cutoff(from now: Date) -> Date? {
        let days: Int
        switch self {
        case .any: return nil
        case .threeMonths: days = 90
        case .sixMonths: days = 180
        case .oneYear: days = 365
        }
        return Calendar.current.date(byAdding: .day, value: -days, to: now)
    }
}
