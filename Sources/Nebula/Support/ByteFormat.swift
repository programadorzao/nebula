import Foundation

enum ByteFormat {
    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static func string(_ bytes: Int64) -> String {
        // The formatter only speaks the Mac's own language ("Zero KB", the
        // decimal comma); the style takes a locale.
        Language.current == .portuguese && Locale.current.identifier.hasPrefix("pt")
            ? formatter.string(fromByteCount: bytes)
            : bytes.formatted(.byteCount(style: .file).locale(Language.current.locale))
    }
}

enum RelativeDateFormat {
    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f
    }()

    static func string(_ date: Date) -> String {
        formatter.locale = Language.current.locale
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
