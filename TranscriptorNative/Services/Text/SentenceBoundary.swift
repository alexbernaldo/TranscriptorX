import Foundation

/// Where a sentence ends, as in the sentence rules of Unicode (UAX #29): a full stop does not end one inside a number
/// or an address, or after an abbreviation.
enum SentenceBoundary {
    /// Marks of the scripts that put a space, or the end of the text, after the sentence.
    private static let spaced: Set<Character> = [".", "?", "!", "…", "‼", "⁇", "⁈", "⁉"]
    /// Marks that end a sentence whatever comes next: `Sentence_Terminal` of the Unicode database in other scripts.
    private static let always: Set<Character> = [
        "。", "．", "｡", "！", "？", // Chinese and Japanese
        "؟", "۔", "܀", "।", "॥", "։", "።", "፧", "។", "៕", "။", "᠃",
    ]
    private static let closers: Set<Character> = ["\"", "'", "”", "’", "»", "›", ")", "]", "}", "」", "』", "）", "】", "》", "〉"]
    private static let openers = CharacterSet(charactersIn: "\"'“‘«‹([{¿¡-–—")

    /// The place after each sentence that ends, with its quotes and brackets.
    static func ends(in text: Substring, language: String) -> [String.Index] {
        var found: [String.Index] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard isMark(text[index]) else {
                index = text.index(after: index)
                continue
            }
            let afterMarks = text[index...].firstIndex { !isMark($0) } ?? text.endIndex
            let end = text[afterMarks...].firstIndex { !closers.contains($0) } ?? text.endIndex
            if isEnd(text, marks: index..<afterMarks, next: text[end...], language: language) { found.append(end) }
            index = max(end, afterMarks)
        }
        return found
    }

    static func ends(in text: String, language: String) -> [String.Index] { ends(in: text[...], language: language) }

    /// Whether a word, or a whole text, is the last of a sentence. `next` is the word that follows, when it is known.
    static func endsSentence(_ text: String, next: String? = nil, language: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let whole = next.map { text + " " + $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? text
        return ends(in: whole, language: language).contains { whole.distance(from: whole.startIndex, to: $0) == text.count }
    }

    private static func isMark(_ character: Character) -> Bool { spaced.contains(character) || always.contains(character) }

    private static func isEnd(_ text: Substring, marks: Range<String.Index>, next: Substring, language: String) -> Bool {
        if text[marks].contains(where: always.contains) { return true }
        guard next.first?.isWhitespace ?? true else { return false }
        let mark = text[marks]
        guard !mark.contains("?"), !mark.contains("!"), mark.contains(where: { $0 == "." || $0 == "…" }) else { return true }
        let following = next.drop { $0.isWhitespace || closers.contains($0) }.first
        // «Pues... no sé.»
        guard mark == "." else { return following?.isLowercase != true }
        let before = text[..<marks.lowerBound]
        let word = before[(before.lastIndex { $0.isWhitespace }.map(before.index(after:)) ?? before.startIndex)...]
        return !Abbreviations.contains(String(word).trimmingCharacters(in: openers), before: following, language: language)
    }
}

/// Words that keep their full stop in the middle of a sentence. Chosen from the sentence break suppressions of
/// Unicode CLDR 48 in Spanish and English (Unicode License v3), without the ones that are also common words.
enum Abbreviations {
    private static let shared: Set<String> = [
        "dr", "mr", "mrs", "prof", "st", "vs", "inc", "ltd", "corp", "col", "rev", "e.g", "i.e", "ph.d", "fig", "jr", "approx",
    ]
    /// They can be the last word too: only a capital letter behind says that the sentence ended.
    private static let last: Set<String> = ["etc", "a.m", "p.m"]
    private static let spanish: Set<String> = [
        "sr", "sra", "srta", "sres", "sras", "srtas", "srs", "dra", "drs", "dras", "dña", "excmo", "excma", "ilmo", "ilma", "exmo", "exma",
        "rvdo", "rdo", "mons", "lic", "lcdo", "lcda", "ldo", "lda", "licdo", "licda", "ing", "arq", "gral", "ud", "uds", "vd", "vds", "vda",
        "sto", "sta", "av", "avda", "ctra", "pza", "dpto", "deptos", "depto", "cía", "ltda", "hnos", "ntra", "ntro", "figs", "pág", "págs", "admón",
        "núm", "núms", "art", "arts", "cap", "caps", "vol", "ed", "tel", "aprox", "p.ej", "ej", "v.gr", "cf", "cfr", "a.c", "d.c", "ee", "uu",
    ]
    private static let english: Set<String> = [
        "ms", "messrs", "sgt", "capt", "lt", "maj", "gen", "gov", "sen", "rep", "hon", "sr", "dept", "est", "adm", "cmdr",
        "u.s", "u.k", "figs", "vol", "pp",
    ]
    /// Only an abbreviation with a number behind: «No. 5», but «He said no.»
    private static let beforeNumber: Set<String> = ["no", "nos", "p", "art", "ch", "sec"]

    static func contains(_ word: String, before next: Character?, language: String) -> Bool {
        let key = word.lowercased()
        if last.contains(key) { return next?.isUppercase != true }
        if shared.contains(key) || word == "Ms" { return true }
        let isEnglish = language.lowercased().hasPrefix("en")
        if isEnglish, beforeNumber.contains(key) { return next?.isNumber == true }
        if isEnglish ? english.contains(key) : spanish.contains(key) { return true }
        // An initial: «J. R. R. Tolkien».
        if word.count == 1, word.first!.isLetter, word.first!.isUppercase { return true }
        // «Trabaja en la U.N.E.D. Ayer», but it can also end a text.
        return next != nil && word.contains(".") && word.split(separator: ".").allSatisfy { $0.count == 1 && $0.first!.isUppercase }
    }
}
