import Foundation

/// Puts the words of an engine together, with the spaces of each script, and cuts them into segments.
public enum WordSentenceGrouping {
    /// A silence that separates two segments, for the engines that write the full stops.
    static let longPause: TimeInterval = 1.5

    public struct TimedWord: Equatable {
        public let start: TimeInterval
        public let end: TimeInterval
        public var text: String
        /// How sure the engine is, 0…1; nil when it does not say.
        public let confidence: Float?

        public init(start: TimeInterval, end: TimeInterval, text: String, confidence: Float? = nil) {
            self.start = start
            self.end = end
            self.text = text
            self.confidence = confidence
        }

        func shifted(by offset: TimeInterval) -> TimedWord {
            TimedWord(start: start + offset, end: end + offset, text: text, confidence: confidence)
        }
    }

    /// Scripts that write without spaces between words: Unicode blocks of Han, kana, bopomofo and Thai, and the wide forms.
    private static let withoutSpaces: [ClosedRange<UInt32>] = [
        0x0E00...0x0E7F, 0x2E80...0x2FDF, 0x3000...0x312F, 0x31A0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF,
    ]

    public static func isCJKOrThaiOrFullWidth(_ character: Character) -> Bool {
        character.unicodeScalars.first.map { scalar in withoutSpaces.contains { $0.contains(scalar.value) } } ?? false
    }

    private static func sticksToPrevious(_ character: Character) -> Bool { ",.;:!?…%)]}»›”’".contains(character) }
    private static func sticksToNext(_ character: Character) -> Bool { "¿¡([{«‹“‘".contains(character) }

    /// Whether two words are written together.
    private static func areTogether(_ one: String, _ other: String) -> Bool {
        guard let last = one.last, let first = other.first else { return true }
        return isCJKOrThaiOrFullWidth(last) || isCJKOrThaiOrFullWidth(first) || sticksToNext(last) || sticksToPrevious(first)
    }

    public static func join(_ words: [String]) -> String {
        var text = ""
        for word in words.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !word.isEmpty {
            text += (areTogether(text, word) ? "" : " ") + word
        }
        return text
    }

    /// A segment ends with its sentence, at a pause, or when it is too long to read at once.
    static func segments(
        from words: [TimedWord], language: String, maxWords: Int = 15, maxSilenceGap: TimeInterval = longPause
    ) -> [TranscriptionSegment] {
        let words = words.filter { !$0.text.allSatisfy(\.isWhitespace) }
        var segments: [TranscriptionSegment] = [], start = 0
        for index in words.indices {
            let next = index + 1 < words.count ? words[index + 1] : nil
            let isLast = next.map { next in
                next.start - words[index].end >= maxSilenceGap || index - start + 1 >= maxWords
                    || isEnd(words[index].text, next: next.text, language: language)
            } ?? true
            guard isLast else { continue }
            segments.append(segment(of: words[start...index]))
            start = index + 1
        }
        return segments
    }

    /// A sentence that trails off («y entonces...») also ends its segment.
    private static func isEnd(_ word: String, next: String, language: String) -> Bool {
        word.hasSuffix("...") || word.hasSuffix("…") || SentenceBoundary.endsSentence(word, next: next, language: language)
    }

    private static func segment(of words: ArraySlice<TimedWord>) -> TranscriptionSegment {
        var text = "", timed: [TranscriptionSegment.WordTimestamp] = []
        for word in words {
            let written = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Each word brings its space, so the text of a segment is the sum of its words.
            let piece = (text.isEmpty || areTogether(text, written) ? "" : " ") + written
            text += piece
            let doubt = word.confidence.flatMap { $0 < TranscriptionSegment.WordTimestamp.storedConfidenceLimit ? $0 : nil }
            timed.append(.init(start: word.start, end: word.end, text: piece, confidence: doubt))
        }
        return TranscriptionSegment(startTime: words.first!.start, endTime: words.last!.end, text: text, words: timed)
    }
}
