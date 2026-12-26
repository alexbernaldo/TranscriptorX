import Foundation

/// Measurements of one run of the transcription pipeline (`tx bench`).
struct BenchReport: Codable, Equatable, Sendable {
    let appVersion: String
    let modelId: String
    let language: String
    let audioSeconds: Double
    let wallSeconds: Double
    /// Seconds in each phase, by name: preprocessing, loadingModel, transcribing, detectingSpeakers.
    let phaseSeconds: [String: Double]
    let appPeakMemoryMB: Double
    /// Largest external tool (ffmpeg, DeepFilter…) since the app started.
    let toolPeakMemoryMB: Double
    let segments: Int
    let words: Int
    let fillers: Int
    let speakers: Int
    /// Speech of two seconds or more without words; nil when the speaker models are not downloaded.
    let uncoveredSpeechSeconds: Double?
}

/// Counts of a transcript, without models.
enum BenchTextMetrics {
    static func words(in text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace)
            .map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }
    }

    static func fillerCount(in text: String, language: String) -> Int {
        let fillers = DictationText.universalFillers.union(DictationText.fillers(for: language))
        return words(in: text).filter(fillers.contains).count
    }

    /// Time covered by words, or by the whole segment when it has no word timestamps.
    static func wordSpans(of segments: [TranscriptionSegment]) -> [TimeSpan] {
        segments.flatMap { segment -> [TimeSpan] in
            guard let words = segment.words, !words.isEmpty else {
                return [TimeSpan(start: segment.startTime, end: segment.endTime)]
            }
            return words.map { TimeSpan(start: $0.start, end: $0.end) }
        }
    }
}
