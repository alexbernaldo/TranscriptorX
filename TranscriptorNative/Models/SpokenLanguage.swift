import Foundation

/// A language that some model of the app can transcribe.
struct SpokenLanguage: Identifiable, Equatable, Sendable {
    /// ISO 639-1 or, without one, ISO 639-3. A script that is not the usual one goes after it: «az-Cyrl».
    let code: String
    let script: WritingScript
    /// The code that Whisper uses, or nil when it does not know the language.
    let whisperCode: String?
    let isInOmnilingual: Bool
    /// Letters wrong out of a hundred, measured by the bench of the app in read sentences (FLEURS).
    let universalErrors: Double?
    let omnilingualErrors: Double?
    /// English name in ISO 639-3, for the languages that macOS cannot name.
    let referenceName: String

    var id: String { code }
    var isMeasured: Bool { universalErrors != nil || omnilingualErrors != nil }

    /// Whether «Más idiomas» makes far fewer mistakes than Universal, or is the only one that hears it. Universal writes the
    /// punctuation, so a small difference is not worth the change.
    var isBetterInOmnilingual: Bool {
        guard isInOmnilingual else { return false }
        guard whisperCode != nil else { return true }
        guard let universalErrors, let omnilingualErrors else { return false }
        return universalErrors - omnilingualErrors >= 5 && omnilingualErrors < universalErrors * 0.75
    }
}

/// Every language of the app, from `spoken-languages.tsv`.
enum SpokenLanguages {
    static let all: [SpokenLanguage] = load()
    private static let byCode = Dictionary(uniqueKeysWithValues: all.map { ($0.code, $0) })
    private static let canonical = Dictionary(uniqueKeysWithValues: all.map { ($0.code.lowercased(), $0.code) })

    /// Offered before the rest of the list.
    static let common = ["es", "en", "fr", "de", "it", "pt", "ca", "gl", "eu", "zh", "ja", "ar"]

    static let whisper = Set(all.filter { $0.whisperCode != nil }.map(\.code))
    static let omnilingual = Set(all.filter(\.isInOmnilingual).map(\.code))
    /// Only the largest Whisper models know Cantonese.
    static let whisperBeforeV3 = whisper.subtracting(["yue"])

    static func language(_ code: String) -> SpokenLanguage? {
        base(code).flatMap { byCode[$0] }
    }

    /// The code of the list for one written in another way: «pt-BR», «es_ES», «jw». Nil for «auto» and for what is not a language.
    static func base(_ code: String) -> String? {
        let parts = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let first = parts.first, first != "auto" else { return nil }
        let language = ["jw": "jv", "iw": "he", "nb": "no", "in": "id", "cmn": "zh"][first] ?? first
        if parts.count > 1, let withScript = canonical["\(language)-\(parts[1])"] { return withScript }
        return canonical[language] ?? (language.count == 2 || language.count == 3 ? language : nil)
    }

    /// How many languages there are in some codes: a language written in two scripts counts once.
    static func count(_ codes: Set<String>) -> Int {
        Set(codes.map { $0.split(separator: "-")[0] }).count
    }

    // MARK: - Names

    /// In the language of the app, as macOS says it: «azerbaiyano (cirílico)».
    static func name(_ code: String, in locale: Locale) -> String {
        let code = base(code) ?? code
        let language = String(code.split(separator: "-").first ?? "")
        guard let entry = byCode[code] else { return locale.localizedString(forLanguageCode: code) ?? code }
        let known = locale.localizedString(forLanguageCode: language).flatMap { $0.lowercased() == language ? nil : $0 }
        let name = known ?? entry.referenceName
        guard code != language, let script = locale.localizedString(forScriptCode: entry.script.code) else { return name }
        return "\(name) (\(script))"
    }

    /// The languages whose name, code or name in themselves has the text.
    static func search(_ text: String, in locale: Locale) -> [SpokenLanguage] {
        let wanted = folded(text)
        guard !wanted.isEmpty else { return all }
        return index(for: locale).filter { entry in entry.words.contains { $0.hasPrefix(wanted) } || entry.name.contains(wanted) }
            .sorted { ($0.name.hasPrefix(wanted) ? 0 : 1, $0.name) < ($1.name.hasPrefix(wanted) ? 0 : 1, $1.name) }
            .map(\.language)
    }

    /// Every language by name.
    static func sorted(in locale: Locale) -> [SpokenLanguage] { index(for: locale).map(\.language) }

    private struct Entry {
        let language: SpokenLanguage
        let name: String
        let words: [String]
    }

    nonisolated(unsafe) private static var indexes: [String: [Entry]] = [:]
    private static let lock = NSLock()

    private static func index(for locale: Locale) -> [Entry] {
        lock.withLock {
            if let known = indexes[locale.identifier] { return known }
            let english = Locale(identifier: "en")
            let entries = all.map { language in
                let name = folded(name(language.code, in: locale))
                let own = Locale(identifier: language.code).localizedString(forLanguageCode: language.code) ?? ""
                let others = [name, folded(self.name(language.code, in: english)), folded(own), folded(language.referenceName)]
                let words = others.flatMap { $0.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }
                return Entry(language: language, name: name, words: Array(Set(words + others + [language.code.lowercased()])))
            }.sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
            indexes[locale.identifier] = entries
            return entries
        }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - File

    private static func load() -> [SpokenLanguage] {
        guard let url = Bundle.main.url(forResource: "spoken-languages", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("spoken-languages.tsv is missing")
            return []
        }
        return parse(text)
    }

    static func parse(_ text: String) -> [SpokenLanguage] {
        text.split(separator: "\n").dropFirst().compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 7 else { return nil }
            return SpokenLanguage(
                code: fields[0], script: WritingScript(code: fields[1]), whisperCode: fields[3].isEmpty ? nil : fields[3],
                isInOmnilingual: fields[2] == "1", universalErrors: Double(fields[4]), omnilingualErrors: Double(fields[5]),
                referenceName: fields[6])
        }
    }
}
