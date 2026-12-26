import Foundation

/// A stretch of audio, in seconds.
struct TimeSpan: Codable, Equatable, Sendable {
    let start: TimeInterval
    let end: TimeInterval

    var duration: TimeInterval { max(0, end - start) }
}

/// Finds speech that no word covers.
enum SpeechCoverage {
    /// Shorter gaps are normal pauses inside a speech turn.
    static let minimumGap: TimeInterval = 2

    /// Sorts the spans and joins the ones that touch or overlap.
    static func merged(_ spans: [TimeSpan]) -> [TimeSpan] {
        var result: [TimeSpan] = []
        for span in spans.filter({ $0.duration > 0 }).sorted(by: { $0.start < $1.start }) {
            if let last = result.last, span.start <= last.end {
                result[result.count - 1] = TimeSpan(start: last.start, end: max(last.end, span.end))
            } else {
                result.append(span)
            }
        }
        return result
    }

    /// Speech spans of at least `minimumGap` without words.
    static func uncovered(speech: [TimeSpan], words: [TimeSpan]) -> [TimeSpan] {
        let words = merged(words)
        var gaps: [TimeSpan] = []
        for span in merged(speech) {
            var position = span.start
            for word in words where word.end > span.start && word.start < span.end {
                gaps.append(TimeSpan(start: position, end: word.start))
                position = max(position, word.end)
            }
            gaps.append(TimeSpan(start: position, end: span.end))
        }
        return gaps.filter { $0.end - $0.start >= minimumGap }
    }
}
