import Foundation

/// Words the engine did not hear clearly.
enum DoubtfulWords {
    static let enabledKey = "editor.marksDoubtfulWords"
    /// Marks about 3 % of the words of a meeting with Parakeet.
    static let limit: Float = 0.75

    static func isDoubtful(_ word: TranscriptionSegment.WordTimestamp) -> Bool {
        guard let confidence = word.confidence else { return false }
        return confidence < limit
    }

    /// Positions in the text of the segment; empty when the text no longer matches its words.
    static func indices(in segment: TranscriptionSegment) -> [Int] {
        guard let words = segment.words, words.contains(where: isDoubtful),
              EditorOperations.wordsMatch(words, text: segment.text) else { return [] }
        return words.indices.filter { isDoubtful(words[$0]) }
    }
}
