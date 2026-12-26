import Foundation

/// Joins what was said to the microphone with what the Mac played, each one transcribed apart.
enum MeetingTranscriptMerger {
    struct Merged {
        let segments: [TranscriptionSegment]
        /// Number of the person at the microphone; nil when they said nothing.
        let me: Int?
        /// Number of the rest when nobody told them apart.
        let others: Int?
    }

    /// With this share of its words in the other track, a whole segment is an echo.
    private static let echoShare = 0.8
    /// Fewer words in a row can be the same by chance.
    private static let shortestEcho = 3

    private enum Voice: Hashable {
        case me
        case other(Int?)
    }

    private struct HeardWord {
        let start: TimeInterval
        let end: TimeInterval
        let text: String
        /// Whether the engine gave its times; otherwise they are approximate.
        let isTimed: Bool
        /// Position in the words of its segment.
        let index: Int
    }

    /// How far apart the same word can be in both tracks. Whisper places its words with less precision.
    static func echoDelay(for engine: ModelEngineKind) -> TimeInterval {
        engine == .whisper ? 1.5 : 0.5
    }

    /// Everything in order of start, with the speakers numbered as they appear.
    static func merge(
        microphone: [TranscriptionSegment], system: [TranscriptionSegment], echoDelay: TimeInterval = 0.5
    ) -> Merged {
        let areToldApart = system.contains { $0.speaker != nil }
        let own = removingEcho(from: microphone, of: system, echoDelay: echoDelay).map { (segment: $0, voice: Voice.me as Voice?) }
        let others = system.map { segment in
            // Someone that the speaker detection could not place stays without a name.
            (segment: segment, voice: areToldApart && segment.speaker == nil ? nil : Voice.other(segment.speaker))
        }
        let all = (own + others).enumerated()
            .sorted { ($0.element.segment.startTime, $0.offset) < ($1.element.segment.startTime, $1.offset) }
            .map(\.element)

        var numbers: [Voice: Int] = [:]
        let segments = all.map { item in
            var segment = item.segment
            segment.speaker = item.voice.map { voice in
                let number = numbers[voice] ?? numbers.count
                numbers[voice] = number
                return number
            }
            return segment
        }
        return Merged(segments: segments, me: numbers[.me], others: numbers[.other(nil)])
    }

    /// Drops what the microphone picked up from the loudspeakers: whole segments, or the words before and after
    /// what the person said.
    static func removingEcho(
        from microphone: [TranscriptionSegment], of system: [TranscriptionSegment], echoDelay: TimeInterval = 0.5
    ) -> [TranscriptionSegment] {
        let played = system.flatMap(words(of:)).sorted { $0.start < $1.start }
        return microphone.compactMap { segment in
            let said = words(of: segment)
            guard !said.isEmpty else { return segment }
            let nearby = played.filter {
                $0.end > segment.startTime - echoDelay && $0.start < segment.endTime + echoDelay
            }
            let echoed = joiningNeighbours(matches(of: said, in: nearby, echoDelay: echoDelay))
            guard Double(echoed.filter { $0 }.count) < echoShare * Double(said.count) else { return nil }
            return removing(Set(zip(said, echoed).filter(\.1).map(\.0.index)), of: segment)
        }
    }

    /// The segment without the groups of echoed words.
    private static func removing(_ echoed: Set<Int>, of segment: TranscriptionSegment) -> TranscriptionSegment? {
        guard let words = segment.words, EditorOperations.wordsMatch(words, text: segment.text) else { return segment }
        var kept: [TranscriptionSegment.WordTimestamp] = []
        var group: [TranscriptionSegment.WordTimestamp] = []
        func closeGroup() {
            if group.count < shortestEcho { kept += group }
            group = []
        }
        for (index, word) in words.enumerated() {
            if echoed.contains(index) {
                group.append(word)
            } else {
                closeGroup()
                kept.append(word)
            }
        }
        closeGroup()
        guard kept.count < words.count else { return segment }
        guard let first = kept.first, let last = kept.last else { return nil }
        var result = segment
        result.words = kept
        result.text = kept.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        if first.start > words[0].start { result.startTime = first.start }
        if last.end < words[words.count - 1].end { result.endTime = last.end }
        return result
    }

    /// A word that was heard differently between two echoed ones is also an echo.
    private static func joiningNeighbours(_ echoed: [Bool]) -> [Bool] {
        echoed.indices.map { index in
            echoed[index] || (index > 0 && index < echoed.count - 1 && echoed[index - 1] && echoed[index + 1])
        }
    }

    /// Speech without text that is not an echo of what the other track has.
    static func unheard(microphone: [TimeSpan], system: [TimeSpan], systemSegments: [TranscriptionSegment]) -> [TimeSpan] {
        let own = microphone.filter { span in
            let covered = systemSegments.reduce(0) { $0 + max(0, min(span.end, $1.endTime) - max(span.start, $1.startTime)) }
            return covered < echoShare * span.duration
        }
        return (own + system).sorted { $0.start < $1.start }
    }

    /// The words of a segment with their times; without them, spread along the segment.
    private static func words(of segment: TranscriptionSegment) -> [HeardWord] {
        if let words = segment.words, !words.isEmpty {
            return words.enumerated().flatMap { index, word in
                plainWords(word.text).map { HeardWord(start: word.start, end: word.end, text: $0, isTimed: true, index: index) }
            }
        }
        let texts = plainWords(segment.text)
        let step = (segment.endTime - segment.startTime) / Double(max(texts.count, 1))
        return texts.enumerated().map { index, text in
            let start = segment.startTime + Double(index) * step
            return HeardWord(start: start, end: start + step, text: text, isTimed: false, index: index)
        }
    }

    private static func plainWords(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// Which words are also in the other track, at the same moment and in the same order.
    private static func matches(of said: [HeardWord], in played: [HeardWord], echoDelay: TimeInterval) -> [Bool] {
        func isSame(_ first: HeardWord, _ second: HeardWord) -> Bool {
            first.text == second.text && (!first.isTimed || !second.isTimed || abs(first.start - second.start) <= echoDelay)
        }
        // Longest common sequence, from the end to the beginning.
        var lengths = [[Int]](repeating: [Int](repeating: 0, count: played.count + 1), count: said.count + 1)
        for i in said.indices.reversed() {
            for j in played.indices.reversed() {
                lengths[i][j] = isSame(said[i], played[j]) ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var result = [Bool](repeating: false, count: said.count)
        var i = 0
        var j = 0
        while i < said.count, j < played.count {
            if isSame(said[i], played[j]) {
                result[i] = true
                i += 1
                j += 1
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return result
    }
}
