import Foundation

/// Turns the words of any engine that runs inside the app into the segments of a transcript.
enum TranscriptAssembler {
    typealias Word = WordSentenceGrouping.TimedWord

    /// `relisten` transcribes a piece of the audio; its words start at zero.
    /// `unheard` is nil when the text could not be compared with the voice.
    static func assemble(
        _ words: [Word], audio: PreparedAudio, language: String, style: TranscriptStyle, terms: [String],
        pause: TimeInterval = WordSentenceGrouping.longPause,
        relisten: ([Float]) async throws -> [Word]
    ) async throws -> (segments: [TranscriptionSegment], unheard: [TimeSpan]?) {
        let rate = Double(AudioLoader.speechSampleRate)
        let samples = audio.samples
        var outcome = SecondListen.Outcome(words: words, unheard: [])
        var isCompared = false
        do {
            let speech = try await audio.speech.value
            outcome.words = StretchedWords.placed(words, on: speech)
            outcome = try await SecondListen.recover(
                outcome.words, speech: speech, duration: Double(samples.count) / rate
            ) { span in
                let range = Int(span.start * rate)..<min(samples.count, Int(span.end * rate))
                return try await relisten(Array(samples[range])).map { $0.shifted(by: span.start) }
            }
            isCompared = true
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            AppLogger.shared.logError(error, context: "Second listen failed", category: .transcription)
        }
        let recovered = outcome.words.count - words.count
        if recovered > 0 || !outcome.unheard.isEmpty {
            AppLogger.shared.log(
                "Second listen: \(recovered) words recovered, \(outcome.unheard.count) spans without text", category: .transcription)
        }
        let words = VocabularyCorrector.correct(outcome.words, terms: terms)
        return (segments(from: words, language: language, style: style, pause: pause), isCompared ? outcome.unheard : nil)
    }

    /// `pause` is the silence that starts another segment, even in the middle of a sentence.
    static func segments(
        from words: [Word], language: String, style: TranscriptStyle, pause: TimeInterval = WordSentenceGrouping.longPause
    ) -> [TranscriptionSegment] {
        let words = style == .clean ? HesitationFilter.clean(words, language: language) : words
        return WordSentenceGrouping.segments(from: words, language: language, maxSilenceGap: pause)
    }
}
