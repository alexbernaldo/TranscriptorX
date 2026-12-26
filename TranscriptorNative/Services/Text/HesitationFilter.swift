import Foundation

/// Drops «eh», «ehm» and «mmm», which the models write even in their clean mode.
enum HesitationFilter {
    typealias Word = WordSentenceGrouping.TimedWord

    /// The word before keeps the end of the sentence and the word after, the capital letter.
    static func clean(_ words: [Word], language: String) -> [Word] {
        let fillers = DictationText.universalFillers.union(DictationText.fillers(for: language))
        var result: [Word] = []
        var needsCapital = false
        for var word in words {
            let bare = word.text.trimmingCharacters(in: .punctuationCharacters)
            // «¿eh?» asks something: it stays.
            if fillers.contains(bare.lowercased()), !word.text.contains("?") {
                needsCapital = needsCapital || bare.first?.isUppercase == true
                if word.text.hasSuffix("."), let last = result.indices.last {
                    let text = result[last].text.trimmingCharacters(in: CharacterSet(charactersIn: ",;:"))
                    result[last].text = ".?!…".contains(text.last ?? " ") ? text : text + "."
                }
                continue
            }
            if needsCapital { word.text = word.text.prefix(1).uppercased() + word.text.dropFirst() }
            result.append(word)
            needsCapital = false
        }
        return result
    }
}
