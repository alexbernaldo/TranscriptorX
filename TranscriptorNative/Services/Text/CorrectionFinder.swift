import AppKit

/// Finds what the user fixes in a text that the app wrote, when it is a name or a term that is worth learning.
enum CorrectionFinder {
    /// More letters than this share are another word, and not one that was misheard.
    private static let maximumDistance = 0.5
    private static let maximumWords = 3
    /// Longer comparisons would be noticed.
    private static let maximumWork = 4_000_000

    /// Names and terms of `corrected` that were written in another way before.
    /// - Parameter isWord: whether the dictionary of the language has it.
    static func terms(from written: String, to corrected: String, isWord: (String) -> Bool) -> [String] {
        let old = ContextTerms.words(in: written)
        let new = ContextTerms.words(in: corrected)
        var seen = Set<String>()
        return changes(from: old.map(\.text), to: new.map(\.text)).flatMap { change -> [String] in
            let heard = old[change.old], fixed = new[change.new]
            guard !heard.isEmpty, !fixed.isEmpty, heard.count <= maximumWords + 1, fixed.count <= maximumWords,
                  soundsLike(heard.map(\.text).joined(), fixed.map(\.text).joined()) else { return [] }
            return terms(in: Array(fixed), isWord: isWord)
        }.filter { seen.insert($0.lowercased()).inserted }
    }

    /// The words that are not in the dictionary, or that have the capital letters of a name. Together, they are one term.
    private static func terms(in words: [ContextTerms.Word], isWord: (String) -> Bool) -> [String] {
        words.split { word in
            if word.isTerm { return false }
            guard word.text.filter(\.isLetter).count >= 3 else { return true }
            if word.isCapitalized, !word.startsSentence { return false }
            return word.text.count < 5 || isWord(word.text)
        }.map { $0.map(\.text).joined(separator: " ") }
    }

    private static func soundsLike(_ heard: String, _ fixed: String) -> Bool {
        func letters(_ text: String) -> [Character] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
        }
        let heard = letters(heard), fixed = letters(fixed)
        guard !heard.isEmpty, !fixed.isEmpty else { return false }
        return Double(VocabularyCorrector.distance(heard, fixed)) / Double(max(heard.count, fixed.count)) <= maximumDistance
    }

    /// The runs of words that are different, in order.
    static func changes(from old: [String], to new: [String]) -> [(old: Range<Int>, new: Range<Int>)] {
        let start = zip(old, new).prefix { $0 == $1 }.count
        let end = zip(old[start...].reversed(), new[start...].reversed()).prefix { $0 == $1 }.count
        let a = Array(old[start..<(old.count - end)]), b = Array(new[start..<(new.count - end)])
        guard !a.isEmpty || !b.isEmpty, a.count * b.count <= maximumWork else { return [] }

        // Longest common subsequence, from the end.
        var lengths = [[Int32]](repeating: [Int32](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() {
            for j in b.indices.reversed() {
                lengths[i][j] = a[i] == b[j] ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var changes: [(old: Range<Int>, new: Range<Int>)] = []
        var i = 0, j = 0, from = (0, 0)
        func close() {
            guard from != (i, j) else { return }
            changes.append((from.0 + start..<i + start, from.1 + start..<j + start))
        }
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                close()
                i += 1
                j += 1
                from = (i, j)
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        i = a.count
        j = b.count
        close()
        return changes
    }

    /// The dictionary of macOS. Without one for the language, every word counts as known, so nothing is proposed by mistake.
    @MainActor
    static func isWord(_ word: String, language: String?) -> Bool {
        let checker = NSSpellChecker.shared
        guard let language = language.flatMap(SpokenLanguages.base) ?? LocalizationManager.languageOfTheMac,
              let dictionary = checker.availableLanguages.first(where: { $0 == language || $0.hasPrefix(language + "_") }) else { return true }
        let missing = checker.checkSpelling(
            of: word, startingAt: 0, language: dictionary, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return missing.location == NSNotFound
    }
}
