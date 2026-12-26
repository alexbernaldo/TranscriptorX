import Foundation

/// Listens again to the speech that was left without text.
enum SecondListen {
    typealias Word = WordSentenceGrouping.TimedWord

    struct Outcome: Equatable {
        var words: [Word]
        /// Speech that is still without text.
        var unheard: [TimeSpan]
    }

    /// Context around the gap, so that its first and last words are not cut.
    static let padding: TimeInterval = 1
    /// A word this close to the edge may be the one already written there.
    private static let edge: TimeInterval = 0.5

    /// `transcribe` returns the words of a span, on the clock of the whole file.
    static func recover(
        _ words: [Word], speech: [TimeSpan], duration: TimeInterval,
        transcribe: (TimeSpan) async throws -> [Word]
    ) async throws -> Outcome {
        let gaps = uncovered(speech, by: words)
        guard !gaps.isEmpty else { return Outcome(words: words, unheard: []) }
        var result = words
        for gap in gaps {
            try Task.checkCancellation()
            let found = try await transcribe(
                TimeSpan(start: max(0, gap.start - padding), end: min(duration, gap.end + padding)))
            result += inside(gap, found: found, written: words)
        }
        result.sort { $0.start < $1.start }
        return Outcome(words: result, unheard: uncovered(speech, by: result))
    }

    private static func uncovered(_ speech: [TimeSpan], by words: [Word]) -> [TimeSpan] {
        SpeechCoverage.uncovered(speech: speech, words: words.map { TimeSpan(start: $0.start, end: $0.end) })
    }

    /// The found words centred in the gap, without the ones already written at its edges.
    private static func inside(_ gap: TimeSpan, found: [Word], written: [Word]) -> [Word] {
        func same(_ left: Word?, _ right: Word?) -> Bool {
            guard let left, let right else { return false }
            return TranscriptionAnomalyDetector.words(in: left.text) == TranscriptionAnomalyDetector.words(in: right.text)
        }
        var words = found.filter { gap.start < ($0.start + $0.end) / 2 && ($0.start + $0.end) / 2 < gap.end }
        if let first = words.first, first.start < gap.start + edge,
           same(first, written.last { $0.end <= gap.start + 0.01 }) { words.removeFirst() }
        if let last = words.last, last.end > gap.end - edge,
           same(last, written.first { $0.start >= gap.end - 0.01 }) { words.removeLast() }
        return words
    }
}
