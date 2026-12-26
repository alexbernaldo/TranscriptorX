import Foundation

/// Cuts a transcript into paragraphs: a new one when somebody else speaks, after a long silence, and every few
/// sentences in a long turn, where the speaker stops to breathe.
enum ParagraphBreaks {
    /// Seconds without anybody speaking that separate two subjects, when the sentence was finished.
    private static let silence: TimeInterval = 3
    /// The sentences of a paragraph. A turn is only cut when it gives two whole ones.
    private static let sentences = 3
    /// How many sentences more a paragraph can have to end at a clear pause.
    private static let slack = 1
    private static let clearPause: TimeInterval = 0.6

    /// The segments that start a paragraph, without the first one.
    static func breakIDs(for segments: [TranscriptionSegment], language: String) -> Set<UUID> {
        Set(groups(of: segments, language: language).dropFirst().map { $0[0].id })
    }

    static func paragraphs(for segments: [TranscriptionSegment], language: String) -> [String] {
        groups(of: segments, language: language).compactMap { group in
            WordSentenceGrouping.join(group.map(\.text)).trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        }
    }

    /// A text without times: its blank lines are kept, and only the long blocks are cut.
    static func paragraphs(fromPlainText text: String, language: String) -> [String] {
        var blocks: [[Substring]] = [[]]
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.allSatisfy(\.isWhitespace) { blocks.append([]) } else { blocks[blocks.count - 1].append(line) }
        }
        return blocks.flatMap { cut($0.joined(separator: "\n"), language: language) }
    }

    private static func cut(_ block: String, language: String) -> [String] {
        let ends = SentenceBoundary.ends(in: block, language: language)
        var pieces: [Substring] = [], start = block.startIndex
        if ends.count >= sentences * 2 {
            for end in stride(from: sentences - 1, to: ends.count, by: sentences).map({ ends[$0] }) {
                pieces.append(block[start..<end])
                start = end
            }
        }
        pieces.append(block[start...])
        return pieces.compactMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }
    }

    // MARK: - With times

    private static func groups(of segments: [TranscriptionSegment], language: String) -> [[TranscriptionSegment]] {
        let segments = segments.filter { !$0.isDeleted }.sorted { $0.startTime < $1.startTime }
        var turns: [[TranscriptionSegment]] = []
        for segment in segments {
            if let last = turns.last?.last, last.speaker == segment.speaker,
               segment.startTime - last.endTime < silence || !SentenceBoundary.endsSentence(last.text, next: segment.text, language: language) {
                turns[turns.count - 1].append(segment)
            } else {
                turns.append([segment])
            }
        }
        return turns.flatMap { cut($0, language: language) }
    }

    private static func cut(_ turn: [TranscriptionSegment], language: String) -> [[TranscriptionSegment]] {
        let counts = turn.map { SentenceBoundary.ends(in: $0.text, language: language).count }
        guard counts.reduce(0, +) >= sentences * 2 else { return [turn] }
        func pause(after index: Int) -> TimeInterval { index + 1 < turn.count ? turn[index + 1].startTime - turn[index].endTime : 0 }

        var groups: [[TranscriptionSegment]] = [], start = 0, said = 0, index = 0
        while index < turn.count {
            said += counts[index]
            if said >= sentences, SentenceBoundary.endsSentence(turn[index].text, language: language) {
                var end = index, more = 0
                for later in turn.indices.dropFirst(index + 1) {
                    more += counts[later]
                    guard more <= slack else { break }
                    if pause(after: later) >= clearPause, pause(after: later) > pause(after: end) * 2,
                       SentenceBoundary.endsSentence(turn[later].text, language: language) { end = later }
                }
                groups.append(Array(turn[start...end]))
                (start, said, index) = (end + 1, 0, end)
            }
            index += 1
        }
        if start < turn.count { groups.append(Array(turn[start...])) }
        return groups
    }
}
