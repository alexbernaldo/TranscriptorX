import Foundation

/// Names and terms the user wants spelled right, for files and dictation.
enum Vocabulary {
    /// The key of earlier versions, when only dictation used the list.
    private static let key = "dictation.customWords"

    static var words: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Whisper learns spellings from its prompt.
    static func prompt(_ prompt: String, adding words: [String]) -> String {
        ([prompt] + [words.joined(separator: ", ")]).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

extension TranscriptionSettings {
    /// What has to be spelled right in this audio. Its own terms go first.
    var terms: [String] {
        var seen = Set<String>()
        return (ContextTerms.terms(in: context ?? "") + Vocabulary.words).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Whisper keeps the end of a long prompt, so what is said of this audio goes last.
    var whisperPrompt: String {
        [Vocabulary.prompt(initialPrompt, adding: Vocabulary.words), String((context ?? "").prefix(600))]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Replaces misheard words with the user's terms.
enum VocabularyCorrector {
    typealias Word = WordSentenceGrouping.TimedWord

    /// Share of letters that may differ.
    static let maximumDistance = 0.25
    /// A surer word is left alone.
    static let maximumConfidence: Float = 0.6
    /// Stricter limits for the engines that give no confidence.
    static let maximumDistanceWithoutConfidence = 0.15
    static let minimumLetters = 5

    static func correct(_ words: [Word], terms: [String]) -> [Word] {
        let terms = terms.map { $0.split(separator: " ").map(String.init) }.filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }
        guard !terms.isEmpty else { return words }
        var result = words
        var index = 0
        while index < result.count {
            if index + 1 < result.count, let whole = split(result[index], result[index + 1], terms) {
                result.replaceSubrange(index...(index + 1), with: [whole])
                index += 1
                continue
            }
            let match = terms.first { index + $0.count <= result.count && matches(result[index..<(index + $0.count)], $0) }
            guard let match else { index += 1; continue }
            for (offset, text) in match.enumerated() {
                let bare = result[index + offset].text.trimmingCharacters(in: .punctuationCharacters)
                guard let range = result[index + offset].text.range(of: bare), !bare.isEmpty else { continue }
                result[index + offset].text.replaceSubrange(range, with: text)
            }
            index += match.count
        }
        return result
    }

    /// «con Lumen» → «Conlumen»: two heard words that spell one term exactly.
    private static func split(_ first: Word, _ second: Word, _ terms: [[String]]) -> Word? {
        let heard = folded(first.text) + folded(second.text)
        guard heard.count >= minimumLetters, first.text.last?.isPunctuation == false,
              let term = terms.first(where: { $0.count == 1 && folded($0[0]) == heard }) else { return nil }
        let end = second.text.reversed().prefix { $0.isPunctuation }.reversed()
        return Word(start: first.start, end: second.end, text: term[0] + String(end), confidence: first.confidence)
    }

    private static func matches(_ words: ArraySlice<Word>, _ term: [String]) -> Bool {
        let heard = folded(words.map(\.text).joined())
        let wanted = folded(term.joined())
        guard !heard.isEmpty else { return false }
        // Only the capital letters or the accents differ.
        if heard == wanted { return true }
        guard wanted.count >= minimumLetters else { return false }
        let confidence = words.compactMap(\.confidence).min()
        if let confidence, confidence > maximumConfidence { return false }
        let limit = confidence == nil ? maximumDistanceWithoutConfidence : maximumDistance
        return Double(distance(heard, wanted)) / Double(max(heard.count, wanted.count)) <= limit
    }

    private static func folded(_ text: String) -> [Character] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }.map { $0 }
    }

    /// Levenshtein distance.
    static func distance(_ left: [Character], _ right: [Character]) -> Int {
        var row = Array(0...right.count)
        for (i, a) in left.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, b) in right.enumerated() {
                let cost = min(diagonal + (a == b ? 0 : 1), row[j] + 1, row[j + 1] + 1)
                diagonal = row[j + 1]
                row[j + 1] = cost
            }
        }
        return row[right.count]
    }
}
