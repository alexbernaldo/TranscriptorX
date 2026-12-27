import Foundation

/// Joins what was said to the microphone with what the Mac played, each one transcribed apart.
enum MeetingTranscriptMerger {
    struct Merged {
        let segments: [TranscriptionSegment]
        /// Number of the person at the microphone; nil when they said nothing or several share it, since then nobody knows who the user is.
        let me: Int?
        /// Number of the rest when nobody told them apart.
        let others: Int?

        /// By number of speaker.
        var names: [String: String] {
            var names: [String: String] = [:]
            if let me { names["\(me)"] = TXL.t("speakers.me", "Yo") }
            if let others { names["\(others)"] = TXL.t("speakers.others", "Los demás") }
            return names
        }
    }

    /// With this share of its words in the other track, a whole segment is an echo.
    private static let echoShare = 0.8
    /// Fewer words in a row can be the same by chance.
    private static let shortestEcho = 3

    private enum Voice: Hashable {
        case own(Int?)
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
    /// - Parameter people: how many speak at both sides, when the user says it
    static func merge(
        microphone: [TranscriptionSegment], system: [TranscriptionSegment], echoDelay: TimeInterval = 0.5, people: Int? = nil
    ) -> Merged {
        var tracks = [removingEcho(from: microphone, of: system, echoDelay: echoDelay), system]
        if let people { tracks = keeping(people, of: tracks) }
        let isShared = voices(in: tracks[0]).count > 1, areToldApart = !voices(in: tracks[1]).isEmpty
        let own = tracks[0].map { segment in
            (segment: segment, voice: isShared ? segment.speaker.map { Voice.own($0) } : Voice.own(nil))
        }
        let others = tracks[1].map { segment in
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
        return Merged(segments: segments, me: numbers[.own(nil)], others: numbers[.other(nil)])
    }

    /// The people that were told apart in a track.
    static func voices(in track: [TranscriptionSegment]) -> Set<Int> { Set(track.compactMap(\.speaker)) }

    /// Leaves the ones who speak the most, with at least one at each side. The rest is of who speaks beside.
    private static func keeping(_ people: Int, of tracks: [[TranscriptionSegment]]) -> [[TranscriptionSegment]] {
        let found = tracks.enumerated().flatMap { index, track in
            voices(in: track).sorted().map { speaker in
                (track: index, speaker: speaker, seconds: track.filter { $0.speaker == speaker }.reduce(0) { $0 + $1.endTime - $1.startTime })
            }
        }.sorted { $0.seconds > $1.seconds }
        var kept = tracks.indices.map { index in Set(found.first { $0.track == index }.map { [$0.speaker] } ?? []) }
        let places = max(0, people - tracks.filter { !$0.isEmpty }.count)
        for voice in found.filter({ !kept[$0.track].contains($0.speaker) }).prefix(places) { kept[voice.track].insert(voice.speaker) }
        return zip(tracks, kept).map { track, kept in
            let known = track.filter { $0.speaker.map(kept.contains) ?? false }
            return track.map { segment in
                func distance(_ other: TranscriptionSegment) -> TimeInterval { max(other.startTime - segment.endTime, segment.startTime - other.endTime) }
                guard segment.speaker.map(kept.contains) != true, let near = known.min(by: { distance($0) < distance($1) }) else { return segment }
                var segment = segment
                segment.speaker = near.speaker
                return segment
            }
        }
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
