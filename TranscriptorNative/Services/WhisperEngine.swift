import Foundation

/// Local transcription with whisper.cpp inside the app: the model is loaded once and stays ready.
actor WhisperEngine {
    static let shared = WhisperEngine()
    static let blockSeconds = 30
    typealias Word = WordSentenceGrouping.TimedWord

    /// The model file and whether its Core ML encoder was there when it was loaded.
    private struct Key: Equatable {
        let modelId: String
        let usesCoreML: Bool
    }

    private var loaded: (key: Key, context: WhisperContext)?
    private var loading: (key: Key, task: Task<WhisperContext, Error>)?

    private init() {
        Task { @MainActor in
            ModelMemoryManager.shared.registerUnloadHandler { [weak self] in
                await self?.cleanup(keeping: $0)
            }
        }
    }

    // MARK: - Modelo

    private func context(for modelId: String) async throws -> WhisperContext {
        let service = TranscriptionService.shared
        guard let url = service.getModelPath(for: modelId), FileManager.default.fileExists(atPath: url.path) else {
            throw TranscriptionError.modelNotFound
        }
        let key = Key(modelId: modelId, usesCoreML: service.getCoreMLStatus(for: modelId) == .ready)
        if let loaded, loaded.key == key { return loaded.context }
        if let loading, loading.key == key { return try await loading.task.value }
        loaded = nil
        let start = Date()
        let task = Task { try await WhisperContext.load(url) }
        loading = (key, task)
        defer { if loading?.key == key { loading = nil } }
        let context = try await task.value
        loaded = (key, context)
        let milliseconds = Int(Date().timeIntervalSince(start) * 1000)
        AppLogger.shared.log("Whisper model loaded in \(milliseconds) ms: \(modelId)", category: .model)
        return context
    }

    /// Loads the model and runs it once, so that the first real use does not wait.
    func prepare(_ modelId: String) async throws {
        guard loaded?.key.modelId != modelId else { return }
        let context = try await context(for: modelId)
        _ = try await context.transcribe(
            [Float](repeating: 0, count: AudioLoader.speechSampleRate), options: .init(language: "en"), cancellation: .init())
    }

    func cleanup(keeping modelId: String? = nil) {
        guard loaded?.key.modelId != modelId || modelId == nil else { return }
        loaded = nil
    }

    /// Cancelling the task stops whisper.cpp in the middle of a block.
    private func withCancellation<T>(_ work: (WhisperCancellation) async throws -> T) async throws -> T {
        let cancellation = WhisperCancellation()
        return try await withTaskCancellationHandler {
            try await work(cancellation)
        } onCancel: {
            cancellation.cancel()
        }
    }

    // MARK: - Transcripción

    func transcribe(
        _ audio: PreparedAudio,
        modelId: String,
        settings: TranscriptionSettings,
        onProgress: @escaping (Double) -> Void,
        onSegment: ((TranscriptionService.LiveSegment) -> Void)? = nil,
        onPhase: ((JobPhase) -> Void)? = nil
    ) async throws -> TranscriptionResult {
        onPhase?(.loadingModel)
        let context = try await context(for: modelId)
        return try await withCancellation { cancellation in
            try await transcribe(
                audio, with: context, settings: settings, cancellation: cancellation,
                onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
        }
    }

    private func transcribe(
        _ audio: PreparedAudio, with context: WhisperContext, settings: TranscriptionSettings, cancellation: WhisperCancellation,
        onProgress: @escaping (Double) -> Void,
        onSegment: ((TranscriptionService.LiveSegment) -> Void)?,
        onPhase: ((JobPhase) -> Void)?
    ) async throws -> TranscriptionResult {
        onPhase?(.transcribing)
        let samples = audio.samples
        let speech = await Self.speech(in: samples, settings: settings)
        var options = WhisperOptions(settings: settings)
        if !context.isMultilingual {
            options.language = "en"
        } else if options.language == "auto" {
            onProgress(0)
            options.language = try await LanguageDetector.detect(
                samples: samples, speech: speech, probabilities: context.languageProbabilities) ?? "auto"
        }

        let rate = Double(AudioLoader.speechSampleRate)
        let style = settings.transcriptStyle ?? .clean
        let written = options.translate ? "en" : options.language
        let ignored = TextCleanupPreferences.enabled ? Self.normalized(TextCleanupPreferences.effectiveIgnored) : []
        let blocks = speech.map {
            SpeechBlockPlanner.blocks(samples, speech: $0, sampleRate: AudioLoader.speechSampleRate, maxSeconds: Self.blockSeconds)
        } ?? SpeechBlockPlanner.blocks(samples, sampleRate: AudioLoader.speechSampleRate, maxSeconds: Self.blockSeconds)

        func words(in audio: [Float]) async throws -> [Word] {
            try Task.checkCancellation()
            let segments = try await context.transcribe(audio, options: options, cancellation: cancellation)
            // The invented phrases are complete segments here; later they would be mixed with real text.
            let real = segments.filter { !ignored.contains(Self.normalized(String(decoding: $0.flatMap(\.bytes), as: UTF8.self))) }
            return Self.words(from: real, duration: Double(audio.count) / rate)
        }

        var all: [Word] = []
        for block in blocks {
            onProgress(Double(block.lowerBound) / Double(samples.count))
            let new = try await words(in: Array(samples[block])).map { $0.shifted(by: Double(block.lowerBound) / rate) }
            all += new
            for segment in TranscriptAssembler.segments(from: new, language: written, style: style) {
                onSegment?(.init(startTime: segment.startTime, endTime: segment.endTime, text: segment.text))
            }
        }

        // A translation does not follow the audio word by word: its gaps and its doubts say nothing.
        if options.translate {
            let words = all.map { Word(start: $0.start, end: $0.end, text: $0.text) }
            return TranscriptionResult(
                segments: TranscriptAssembler.segments(from: words, language: written, style: style), showTimestamps: settings.timestamps)
        }
        let (segments, unheard) = try await TranscriptAssembler.assemble(
            all, audio: audio, language: written, style: style, terms: settings.terms, relisten: words(in:))
        var result = TranscriptionResult(segments: segments, showTimestamps: settings.timestamps)
        result.language = SpokenLanguages.base(options.language)
        result.unheardSpans = unheard
        return result
    }

    /// Where someone speaks, or nil to transcribe everything.
    private static func speech(in samples: [Float], settings: TranscriptionSettings) async -> [TimeSpan]? {
        guard settings.useVAD else { return nil }
        do {
            return try await SpeechDetector.shared.speech(
                in: samples, threshold: settings.vadThreshold, minimumSilence: Double(settings.vadMinSilenceDuration) / 1000)
        } catch {
            AppLogger.shared.logError(error, context: "Speech detection failed; transcribing everything", category: .transcription)
            return nil
        }
    }

    // MARK: - Idioma

    /// Language of a file, or nil when it is not clear.
    func detectLanguage(file: URL, modelId: String) async throws -> String? {
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        let audio = try await AudioPreprocessor.prepare(file, settings: .default, in: workspace)
        await ModelMemoryManager.shared.beginUse(modelId)
        defer { Task { @MainActor in await ModelMemoryManager.shared.endUse(modelId) } }
        let context = try await context(for: modelId)
        guard context.isMultilingual else { return nil }
        return try await LanguageDetector.detect(
            samples: audio.samples, speech: try? await audio.speech.value, probabilities: context.languageProbabilities)
    }

    // MARK: - Texto

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normalized(_ texts: [String]) -> Set<String> {
        Set(texts.map { normalized($0) })
    }

    /// Joins the tokens in words. A word is as sure as its least sure token, without counting the punctuation.
    static func words(from segments: [[WhisperToken]], duration: TimeInterval) -> [Word] {
        var words: [Word] = []
        for segment in segments {
            var current: (text: String, start: TimeInterval, end: TimeInterval, confidence: Float?)?
            func close() {
                guard let word = current else { return }
                current = nil
                let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                let start = min(max(word.start, words.last?.start ?? 0), duration)
                words.append(.init(start: start, end: min(max(word.end, start), duration), text: text, confidence: word.confidence))
            }
            for piece in pieces(of: segment) {
                if startsWord(piece.text, after: current?.text) { close() }
                let confidence = piece.text.contains { $0.isLetter || $0.isNumber } ? piece.confidence : nil
                if let word = current {
                    current = (word.text + piece.text, word.start, piece.end,
                               [word.confidence, confidence].compactMap { $0 }.min())
                } else {
                    current = (piece.text, piece.start, piece.end, confidence)
                }
            }
            close()
        }
        return words
    }

    private static func startsWord(_ text: String, after previous: String?) -> Bool {
        guard let previous, let first = text.first, let last = previous.last else { return true }
        if first.isWhitespace { return true }
        // Chinese, Japanese and Thai have no spaces; their punctuation goes with the word before.
        let marks = text.allSatisfy { $0.isPunctuation || $0.isSymbol }
        return !marks && (WordSentenceGrouping.isCJKOrThaiOrFullWidth(first) || WordSentenceGrouping.isCJKOrThaiOrFullWidth(last))
    }

    /// Tokens joined until their bytes are complete characters.
    private static func pieces(
        of tokens: [WhisperToken]
    ) -> [(text: String, start: TimeInterval, end: TimeInterval, confidence: Float)] {
        var result: [(text: String, start: TimeInterval, end: TimeInterval, confidence: Float)] = []
        var pending: [WhisperToken] = []
        for token in tokens {
            pending.append(token)
            guard let text = String(bytes: pending.flatMap(\.bytes), encoding: .utf8) else { continue }
            result.append((text, pending[0].start, token.end, pending.map(\.probability).min() ?? 0))
            pending = []
        }
        return result
    }
}

private extension WhisperOptions {
    init(settings: TranscriptionSettings) {
        self.init(
            language: SpokenLanguages.language(settings.language)?.whisperCode ?? "auto",
            translate: settings.translate,
            prompt: settings.whisperPrompt,
            temperature: Float(settings.temperature),
            beamSize: settings.beamSize,
            bestOf: settings.bestOf,
            entropyThreshold: Float(settings.entropyThreshold),
            noSpeechThreshold: Float(settings.noSpeechThreshold),
            suppressNonSpeech: settings.suppressNonSpeech)
    }
}
