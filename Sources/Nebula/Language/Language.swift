import Foundation
import Observation

/// The interface languages. Texts are written in Portuguese in the code, as
/// `L("Fechar")`; every other language is a table from those texts.
/// To add one: a case here, its table next to `English.swift`, its code in
/// `Scripts/Info.plist` and in `Scripts/build-app.sh`. `--check language`
/// says what is missing.
///
/// This folder is compiled into the app and the widgets — Foundation only.
enum Language: String, CaseIterable, Identifiable {
    case portuguese = "pt-BR"
    case english = "en"
    var id: String { rawValue }

    /// Its own name for itself, never translated.
    var name: String {
        switch self {
        case .portuguese: return "Português"
        case .english: return "English"
        }
    }

    /// nil for the language the code is written in.
    var table: [String: String]? {
        switch self {
        case .portuguese: return nil
        case .english: return englishTexts
        }
    }

    /// Dates and numbers: this language, with the habits of the Mac's region.
    var locale: Locale {
        switch self {
        case .portuguese: return Locale(identifier: "pt_BR")
        case .english: return Locale(identifier: "en_\(Locale.current.region?.identifier ?? "US")")
        }
    }

    /// Reading it inside a view's `body`, as `L` does, redraws that view when
    /// the language changes.
    static var current: Language {
        get { LanguageStore.shared.language }
        set { if newValue != LanguageStore.shared.language { LanguageStore.shared.language = newValue } }
    }

    // MARK: Choosing

    private static let key = "AppleLanguages" as CFString

    /// nil follows the Mac. Kept where macOS keeps the language chosen for one
    /// app in its own Settings, so both always agree and the standard menus
    /// follow too (those only after reopening).
    static var choice: Language? {
        get { match(CFPreferencesCopyValue(key, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)) }
        set {
            CFPreferencesSetAppValue(key, newValue.map { [$0.rawValue] as CFArray }, kCFPreferencesCurrentApplication)
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
            current = preferred()
        }
    }

    /// What the app should use now. Anyone whose Mac isn't in Portuguese gets
    /// English.
    static func preferred() -> Language {
        choice ?? match(CFPreferencesCopyValue(key, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)) ?? .english
    }

    /// Only the first language counts: someone with a Mac in French and
    /// Portuguese as the second language still gets English.
    static func match(_ languages: Any?) -> Language? {
        guard let first = (languages as? [String])?.first?.lowercased() else { return nil }
        return first.hasPrefix("pt") ? .portuguese : .english
    }
}

@Observable
final class LanguageStore {
    static let shared = LanguageStore()
    var language: Language

    private init() {
        // `--language en` is for the checks and the drawings of the screens.
        let arguments = CommandLine.arguments
        let asked = arguments.firstIndex(of: "--language").flatMap { arguments.dropFirst($0 + 1).first }
        language = asked.flatMap(Language.init(rawValue:)) ?? .preferred()
    }
}

/// A text of the interface, in the current language.
///
/// `context` is for a word that needs two translations: "Desligar" turns a
/// setting off or shuts the Mac down.
func L(_ text: LocalText, in context: String? = nil) -> String {
    text.string(in: .current, context: context)
}

/// Keeps the values apart from the text, so "Mover {} para a Lixeira" can be
/// looked up and the translation can put the value somewhere else.
struct LocalText: ExpressibleByStringInterpolation {
    let key: String
    var values: [String] = []

    init(stringLiteral value: String) { key = value }

    init(stringInterpolation parts: Parts) {
        key = parts.key
        values = parts.values
    }

    struct Parts: StringInterpolationProtocol {
        var key = ""
        var values: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + interpolationCount * 2) }
        mutating func appendLiteral(_ literal: String) { key += literal }
        mutating func appendInterpolation<Value: CustomStringConvertible>(_ value: Value) {
            key += "{}"
            values.append(value.description)
        }
    }

    func string(in language: Language, context: String? = nil) -> String {
        guard let table = language.table else { return Self.fill(key, values) }
        return Self.fill(context.flatMap { table["\(key)#\($0)"] } ?? table[key] ?? key, values)
    }

    /// "{}" takes the next value; "{2}" a given one, for another word order.
    static func fill(_ text: String, _ values: [String]) -> String {
        guard !values.isEmpty else { return text }
        var result = "", next = 0, rest = text[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            result += rest[..<open]
            let inside = rest[rest.index(after: open)..<close]
            let index = inside.isEmpty ? next : (Int(inside) ?? 0) - 1
            if inside.isEmpty { next += 1 }
            if values.indices.contains(index) { result += values[index] }
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
}

enum LocalDate {
    /// Always 24 hours, like the rules of the schedule.
    static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// "seg. 29/12" or "Mon, 12/29": Portuguese keeps the exact pattern,
    /// other languages get the same fields in the order of their region.
    static func text(_ date: Date, _ pattern: String, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Language.current.locale
        f.timeZone = timeZone
        if Language.current == .portuguese { f.dateFormat = pattern } else { f.setLocalizedDateFormatFromTemplate(pattern) }
        return f.string(from: date)
    }
}
