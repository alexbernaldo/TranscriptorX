import Foundation
import NaturalLanguage

/// Names and terms in what the user writes about an audio. Whisper reads the whole text; the other engines only take terms.
enum ContextTerms {
    static let limit = 50

    struct Word {
        let text: String
        let range: Range<String.Index>
        let startsSentence: Bool

        var isCapitalized: Bool { text.first?.isUppercase == true }
        /// «SLURM», «GitHub» or «GPT-4»: a term wherever it is.
        var isTerm: Bool {
            guard text.first?.isLetter == true, text.count >= 2 else { return false }
            return text.dropFirst().contains { $0.isUppercase || $0.isNumber }
        }
    }

    static func terms(in context: String) -> [String] {
        var seen = Set<String>()
        return context.components(separatedBy: .newlines)
            .flatMap { listed(in: $0) ?? named(in: $0) }
            .filter { $0.count >= 2 && seen.insert($0.lowercased()).inserted }
            .prefix(limit).map { $0 }
    }

    /// «Conlumen, Andrés Molina y SLURM», with or without «Nombres:» before.
    private static func listed(in line: String) -> [String]? {
        let line = line.split(separator: ":", maxSplits: 1).last.map(String.init) ?? line
        let items = line.replacingOccurrences(of: #"\s+(y|e|and|&)\s+"#, with: ",", options: .regularExpression)
            .components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".-•*«»\"“”"))) }
            .filter { !$0.isEmpty }
        guard !items.isEmpty, items.allSatisfy(isItem) else { return nil }
        return items
    }

    /// «Con Marta» is a sentence, not a name.
    private static let linkingWords: Set<String> = [
        "a", "con", "de", "del", "el", "en", "la", "las", "los", "mi", "para", "por", "sobre", "un", "una",
        "about", "an", "for", "in", "my", "of", "on", "the", "with"
    ]

    /// Up to three words, and all of them with a capital letter or none: «Reunión semanal» starts a sentence, it is not a name.
    private static func isItem(_ item: String) -> Bool {
        let words = item.split(separator: " ")
        guard words.count <= 3, !linkingWords.contains(words[0].lowercased()) else { return false }
        return Set(words.map { $0.first?.isUppercase == true }).count == 1
    }

    /// «Marta», and not «Profesor» or «Hablante 2».
    static func isPerson(_ name: String) -> Bool {
        guard name.first?.isUppercase == true, !name.contains(where: \.isNumber), name.split(separator: " ").count <= 4 else { return false }
        // A name is only recognised inside a sentence.
        let sentences: [(NLLanguage, String)] = [
            (.spanish, "Ayer hablé con \(name) por teléfono."), (.english, "Yesterday I spoke with \(name) on the phone.")]
        return sentences.contains { language, sentence in
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = sentence
            tagger.setLanguage(language, range: sentence.startIndex..<sentence.endIndex)
            guard let range = sentence.range(of: name) else { return false }
            return tagger.tag(at: range.lowerBound, unit: .word, scheme: .nameType).0 == .personalName
        }
    }

    /// Runs of words with a capital letter, but the one that starts a sentence only if it is a name.
    private static func named(in line: String) -> [String] {
        let letters = line.filter(\.isLetter)
        // All in capitals: they say nothing.
        guard letters.contains(where: \.isLowercase) else { return [] }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = line
        func tag(_ word: Word) -> NLTag? { tagger.tag(at: word.range.lowerBound, unit: .word, scheme: .nameType).0 }
        let names: Set<NLTag> = [.personalName, .placeName, .organizationName]

        var terms: [String] = [], run: [Word] = []
        func close() {
            if let first = run.first, first.startsSentence, !first.isTerm, !names.contains(tag(first) ?? .other) { run.removeFirst() }
            defer { run = [] }
            guard !run.isEmpty else { return }
            terms.append(run.map(\.text).joined(separator: " "))
            // People are also called by one of their names.
            if run.count > 1, tag(run[0]) == .personalName { terms += run.map(\.text).filter { $0.count >= 5 } }
        }
        for word in words(in: line) {
            if let last = run.last, line[last.range.upperBound..<word.range.lowerBound] != " " { close() }
            if word.isCapitalized || word.isTerm { run.append(word) } else { close() }
        }
        close()
        return terms
    }

    static func words(in line: String) -> [Word] {
        let pattern = #"[\p{L}\p{N}](?:[\p{L}\p{N}'’+#./_-]*[\p{L}\p{N}+#])?"#
        var words: [Word] = [], start = line.startIndex
        while let range = line.range(of: pattern, options: .regularExpression, range: start..<line.endIndex) {
            let before = line[..<range.lowerBound].last { !$0.isWhitespace && !"«\"“(¿¡-•*".contains($0) }
            words.append(Word(text: String(line[range]), range: range, startsSentence: before.map { ".!?:…".contains($0) } ?? true))
            start = range.upperBound
        }
        return words
    }
}
