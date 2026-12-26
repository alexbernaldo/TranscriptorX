import Foundation

/// Whisper gives a silence to the words next to it: an «y» lasted 26 seconds. They go back to where someone speaks.
enum StretchedWords {
    typealias Word = WordSentenceGrouping.TimedWord

    /// No word lasts more.
    static let longest: TimeInterval = 2

    static func placed(_ words: [Word], on speech: [TimeSpan]) -> [Word] {
        var result = words
        var index = 0
        while index < result.count {
            var end = index
            while end < result.count, result[end].end - result[end].start > longest { end += 1 }
            if end > index { result.replaceSubrange(index..<end, with: place(Array(result[index..<end]), on: speech)) }
            index = max(end, index + 1)
        }
        return result
    }

    /// The words take the speech of their span in order, each one as much as its letters.
    private static func place(_ words: [Word], on speech: [TimeSpan]) -> [Word] {
        let first = words[0].start, last = words[words.count - 1].end
        var pieces = speech.compactMap { span -> TimeSpan? in
            let start = max(span.start, first), end = min(span.end, last)
            return end - start > 0.05 ? TimeSpan(start: start, end: end) : nil
        }
        let letters = words.map { Double($0.text.filter { $0.isLetter || $0.isNumber }.count + 1) }
        if pieces.isEmpty {
            // Nobody speaks there: they go with the word that follows.
            pieces = [TimeSpan(start: max(first, last - letters.reduce(0, +) * 0.08), end: last)]
        }
        let perLetter = pieces.reduce(0) { $0 + $1.end - $1.start } / letters.reduce(0, +)
        var spoken = 0.0
        return zip(words, letters).map { word, count in
            let from = spoken
            spoken += count * perLetter
            let parts = overlap(from, spoken, with: pieces)
            // A sentence ends before the silence, and any other word goes after it.
            let endsSentence = word.text.last.map { ".?!…".contains($0) } ?? false
            guard var part = endsSentence ? parts.first : parts.last else { return word }
            if part.end - part.start > longest {
                part = endsSentence ? TimeSpan(start: part.start, end: part.start + longest) : TimeSpan(start: part.end - longest, end: part.end)
            }
            return Word(start: part.start, end: part.end, text: word.text, confidence: word.confidence)
        }
    }

    /// Where a stretch of the time with speech falls in the audio.
    private static func overlap(_ from: TimeInterval, _ to: TimeInterval, with pieces: [TimeSpan]) -> [TimeSpan] {
        var passed = 0.0
        return pieces.compactMap { piece in
            let length = piece.end - piece.start
            defer { passed += length }
            let start = max(from, passed), end = min(to, passed + length)
            return end - start > 0.001 ? TimeSpan(start: piece.start + start - passed, end: piece.start + end - passed) : nil
        }
    }
}
