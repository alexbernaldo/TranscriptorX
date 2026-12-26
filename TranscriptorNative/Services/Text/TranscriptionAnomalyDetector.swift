import Foundation

/// A phrase that is written many times in a row.
struct PhraseLoop: Equatable, Sendable {
    let phrase: String
    let times: Int
    let start: TimeInterval
}

/// What may be wrong in a transcript, and the numbers that the details show.
struct AnomalyReport: Equatable, Sendable {
    enum Warning: Equatable, Sendable {
        /// The voice detector heard speech there, and no word covers it.
        case unheardSpeech([ClosedRange<TimeInterval>])
        case emptyStretch(ClosedRange<TimeInterval>)
        case loop(PhraseLoop)
        case littleText(Double)
        case repeatedSentences(Int)
    }

    /// The longest part without text, whatever sounds there.
    let longestEmptyStretch: ClosedRange<TimeInterval>?
    /// Part of the audio that has text; nil when the audio is too short to tell.
    let textShare: Double?
    /// Times that a sentence appears again.
    let repeatedSentenceCount: Int
    /// The most serious problem; nil when there is none.
    let warning: Warning?

    var hasAnomalies: Bool { warning != nil }
}

/// Looks for lost text and for models that got stuck. The limits are explained in `docs/text-rules.md`.
enum TranscriptionAnomalyDetector {
    /// Without data of the voice, only a stretch this long is suspicious.
    static let suspiciousStretch: TimeInterval = 180
    static let lowTextShare = 0.5
    private static let shortAudio: TimeInterval = 30

    /// People repeat a word up to six times in a row, and a short phrase up to five.
    private static let loopTimes = 4
    private static let loopWords = 12
    private static let singleWordLoopTimes = 8
    private static let longestLoopPhrase = 15

    /// Shorter sentences are repeated in any conversation.
    private static let sentenceWords = 5
    /// Saying a sentence twice is normal.
    private static let suspiciousAppearances = 3

    /// `unheard` is the speech without text, or nil when nobody compared the text with the voice.
    static func analyze(
        _ segments: [TranscriptionSegment], duration: TimeInterval, unheard: [TimeSpan]? = nil
    ) -> AnomalyReport {
        let written = segments.filter { !$0.isDeleted }.sorted { $0.startTime < $1.startTime }
        let words = written.map { Self.words(in: $0.text) }
        let covered = SpeechCoverage.merged(
            written.map { TimeSpan(start: max(0, $0.startTime), end: min(duration, $0.endTime)) })
        let stretch = longestStretch(between: covered, duration: duration)
        let share = duration < shortAudio ? nil : covered.reduce(0) { $0 + $1.duration } / duration
        let sentences = Dictionary(grouping: words.filter { $0.count >= sentenceWords }) { $0 }.values.map(\.count)

        func warning() -> AnomalyReport.Warning? {
            if let unheard, !unheard.isEmpty { return .unheardSpeech(unheard.map { $0.start...max($0.start, $0.end) }) }
            // Once the text is compared with the voice, what is left empty is silence.
            if unheard == nil, let stretch, stretch.upperBound - stretch.lowerBound >= suspiciousStretch {
                return .emptyStretch(stretch)
            }
            if let loop = firstLoop(in: words, starts: written.map(\.startTime)) { return .loop(loop) }
            if unheard == nil, let share, share < lowTextShare { return .littleText(share) }
            let stuck = sentences.filter { $0 >= suspiciousAppearances }.count
            return stuck > 0 ? .repeatedSentences(stuck) : nil
        }

        return AnomalyReport(
            longestEmptyStretch: stretch, textShare: share,
            repeatedSentenceCount: sentences.reduce(0) { $0 + $1 - 1 }, warning: warning())
    }

    /// The words in lower case and without marks. Scripts without spaces give one word per character.
    static func words(in text: String) -> [String] {
        var words: [String] = []
        var word = ""
        func finish() {
            if !word.isEmpty { words.append(word) }
            word = ""
        }
        for character in text.lowercased() {
            if isWrittenWithoutSpaces(character) {
                finish()
                words.append(String(character))
            } else if character.isLetter || character.isNumber {
                word.append(character)
            } else if character != "'" && character != "’" {
                finish()
            }
        }
        finish()
        return words
    }

    /// Chinese, Japanese, Thai, Lao, Burmese and Khmer.
    private static func isWrittenWithoutSpaces(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, scalar.value >= 0x0E00 else { return false }
        if scalar.properties.isIdeographic { return true }
        switch scalar.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF: return character.isLetter
        default: return false
        }
    }

    private static func longestStretch(between covered: [TimeSpan], duration: TimeInterval) -> ClosedRange<TimeInterval>? {
        let starts = [0] + covered.map(\.end)
        let ends = covered.map(\.start) + [duration]
        return zip(starts, ends).filter { $0 < $1 }.map { $0...$1 }
            .max { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }
    }

    /// The first phrase, of up to `longestLoopPhrase` words, that is written again and again without anything between.
    private static func firstLoop(in sentences: [[String]], starts: [TimeInterval]) -> PhraseLoop? {
        var numbers: [String: Int] = [:]
        var words: [Int] = []
        var texts: [String] = []
        var times: [TimeInterval] = []
        for (sentence, start) in zip(sentences, starts) {
            for word in sentence {
                words.append(numbers[word, default: numbers.count])
                numbers[word] = words.last
                texts.append(word)
                times.append(start)
            }
        }
        for first in words.indices {
            for length in 1...longestLoopPhrase where first + length < words.count && words[first] == words[first + length] {
                // While each word equals the one a phrase later, the phrase goes on.
                var end = first
                while end + length < words.count, words[end] == words[end + length] { end += 1 }
                let count = (end - first) / length + 1
                guard count >= singleWordLoopTimes || (count >= loopTimes && count * length >= loopWords) else { continue }
                let phrase = texts[first..<first + length]
                let separator = phrase.allSatisfy { $0.allSatisfy(isWrittenWithoutSpaces) } ? "" : " "
                return PhraseLoop(phrase: phrase.joined(separator: separator), times: count, start: times[first])
            }
        }
        return nil
    }
}
