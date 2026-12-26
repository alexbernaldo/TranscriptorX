import Foundation

/// Decides the language of a recording from its beginning, its middle and its end.
enum LanguageDetector {
    static let minimumProbability: Float = 0.5
    private static let windowSeconds = 30
    private static let maximumWindows = 3

    /// Most likely language over the windows, or nil when unsure.
    /// `speech` nil means that nobody knows where the speech is, so all the audio counts.
    static func detect(
        samples: [Float], speech: [TimeSpan]?, probabilities: ([Float]) async throws -> [String: Float]
    ) async throws -> String? {
        let voice = speech.map { spans in
            spans.flatMap { samples[clamped($0, count: samples.count)] }
        } ?? samples
        var heard: [[String: Float]] = []
        for window in windows(count: voice.count) {
            try Task.checkCancellation()
            heard.append(try await probabilities(Array(voice[window])))
        }
        return mostLikely(heard)
    }

    /// Up to three separate windows spread over the audio.
    static func windows(count: Int) -> [Range<Int>] {
        let size = windowSeconds * AudioLoader.speechSampleRate
        guard count > 0 else { return [] }
        guard count > size else { return [0..<count] }
        let number = min(maximumWindows, count / size)
        guard number > 1 else { return [0..<size] }
        return (0..<number).map { index in
            let start = (count - size) * index / (number - 1)
            return start..<(start + size)
        }
    }

    static func mostLikely(_ windows: [[String: Float]]) -> String? {
        let totals = windows.reduce(into: [String: Float]()) { $0.merge($1, uniquingKeysWith: +) }
        guard let best = totals.max(by: { $0.value < $1.value }),
              best.value / Float(windows.count) >= minimumProbability else { return nil }
        return best.key
    }

    private static func clamped(_ span: TimeSpan, count: Int) -> Range<Int> {
        let rate = Double(AudioLoader.speechSampleRate)
        let start = min(count, max(0, Int(span.start * rate)))
        return start..<max(start, min(count, Int(span.end * rate)))
    }
}
