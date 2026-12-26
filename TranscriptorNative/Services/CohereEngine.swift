import FluidAudio
import Foundation
import NaturalLanguage

/// How the transcript is written. Cohere and Parakeet models can choose.
enum TranscriptStyle: String, Codable, CaseIterable, Sendable {
    case clean, literal

    var cohereMode: CohereAsrConfig.TranscriptMode { self == .clean ? .clean : .verbatim }
}

/// Local transcription with Cohere Transcribe 2.0 on Core ML and the Neural Engine, through FluidAudio.
actor CohereEngine {
    static let shared = CohereEngine()
    static let nanoId = "cohere-transcribe-2.0-nano"
    static let fullId = "cohere-transcribe-2.0"
    static let blockSeconds = 300
    private static let parallelWindows = 2

    enum CohereError: LocalizedError {
        case unsupportedModel(String)
        case modelNotFound(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedModel(let id): return TXL.f("engine.error.unsupportedModel", "La app no puede usar el modelo %@.", id)
            case .modelNotFound(let id): return TXL.f("engine.error.notDownloaded", "%@ no está descargado.", ModelCatalog.formattedName(for: id))
            }
        }
    }

    private let pipeline = CoherePipeline()
    private var loaded: (id: String, models: CoherePipeline.LoadedModels)?
    private var loading: (id: String, task: Task<CoherePipeline.LoadedModels, Error>)?

    private init() {
        Task { @MainActor in
            ModelMemoryManager.shared.registerUnloadHandler { [weak self] in
                await self?.cleanup(keeping: $0)
            }
        }
    }

    // MARK: - Archivos

    static func model(for modelId: String) -> CohereAsrConfig.Model? {
        switch modelId {
        case nanoId: return .transcribe2Nano
        case fullId: return .transcribe2
        default: return nil
        }
    }

    private static var modelsDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FluidAudio/Models", isDirectory: true)
    }

    static func directory(for model: CohereAsrConfig.Model) -> URL {
        modelsDirectory.appendingPathComponent(model.repo.folderName, isDirectory: true)
    }

    static func isDownloaded(_ modelId: String) -> Bool {
        guard let model = model(for: modelId) else { return false }
        let directory = directory(for: model)
        let required = model == .transcribe2Nano
            ? ModelNames.CohereTranscribe.requiredModelsNanoWithWordTimestamps
            : ModelNames.CohereTranscribe.requiredModelsWithWordTimestamps
        return required.allSatisfy { name in
            let url = directory.appendingPathComponent(name)
            // A compiled model is a folder; this file is the last one Core ML needs.
            let file = name.hasSuffix(".mlmodelc") ? url.appendingPathComponent("coremldata.bin") : url
            return FileManager.default.fileExists(atPath: file.path)
        }
    }

    func download(_ modelId: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let model = Self.model(for: modelId) else { throw CohereError.unsupportedModel(modelId) }
        try await FluidNetworkGate.withUserDownload {
            try await ModelHub.download(model.repo, to: Self.modelsDirectory) { progress($0.fractionCompleted) }
        }
        ModelStorageService.shared.notifyChanged()
    }

    private func loadModels(_ modelId: String) async throws -> CoherePipeline.LoadedModels {
        if let loaded, loaded.id == modelId { return loaded.models }
        guard let model = Self.model(for: modelId) else { throw CohereError.unsupportedModel(modelId) }
        guard Self.isDownloaded(modelId) else { throw CohereError.modelNotFound(modelId) }
        // Someone else may be loading it already: the dictation shortcut and the warm-up, for example.
        if let loading, loading.id == modelId { return try await loading.task.value }
        loaded = nil
        let directory = Self.directory(for: model)
        let task = Task {
            try await CoherePipeline.loadModels(
                encoderDir: directory, decoderDir: directory, vocabDir: directory, model: model)
        }
        loading = (modelId, task)
        defer { if loading?.id == modelId { loading = nil } }
        let models = try await task.value
        loaded = (modelId, models)
        return models
    }

    /// Loads the model and runs it once, so that the first real use does not wait.
    func prepare(_ modelId: String) async throws {
        guard loaded?.id != modelId else { return }
        let models = try await loadModels(modelId)
        _ = try await pipeline.transcribe(
            audio: [Float](repeating: 0, count: AudioLoader.speechSampleRate), models: models, language: .english)
    }

    func cleanup(keeping modelId: String? = nil) {
        guard loaded?.id != modelId || modelId == nil else { return }
        loaded = nil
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
        let samples = audio.samples
        onPhase?(.loadingModel)
        let models = try await loadModels(modelId)

        onPhase?(.transcribing)
        let style = settings.transcriptStyle ?? .clean
        var language = CohereAsrConfig.Language(rawValue: settings.language)
        let blocks = SpeechBlockPlanner.blocks(
            samples, sampleRate: AudioLoader.speechSampleRate, maxSeconds: Self.blockSeconds)
        let rate = Double(AudioLoader.speechSampleRate)
        var words: [WordSentenceGrouping.TimedWord] = []
        for (index, block) in blocks.enumerated() {
            try Task.checkCancellation()
            onProgress(Double(index) / Double(blocks.count))
            let piece = Array(samples[block])
            var output = try await transcribe(piece, models: models, language: language, style: style)
            // Detected Japanese and Chinese lose sentences unless the language is named.
            if language == nil, let detected = Self.detectLanguage(of: output.text), detected.writesWithoutSpaces {
                language = detected
                output = try await transcribe(piece, models: models, language: detected, style: style)
            }
            let new = Self.words(from: output, duration: Double(block.count) / rate)
                .map { $0.shifted(by: Double(block.lowerBound) / rate) }
            words += new
            for segment in TranscriptAssembler.segments(
                from: new, language: language?.rawValue ?? Self.detectLanguage(of: output.text)?.rawValue ?? "auto", style: style) {
                onSegment?(.init(startTime: segment.startTime, endTime: segment.endTime, text: segment.text))
            }
        }

        let spoken = language ?? Self.detectLanguage(of: words.prefix(500).map(\.text).joined(separator: " "))
        let (segments, unheard) = try await TranscriptAssembler.assemble(
            words, audio: audio, language: spoken?.rawValue ?? "auto", style: style, terms: settings.terms
        ) { [language] audio in
            // Literal: a gap with only «eh» is not lost speech.
            Self.words(
                from: try await self.transcribe(audio, models: models, language: language, style: .literal),
                duration: Double(audio.count) / rate)
        }

        var result = TranscriptionResult(segments: segments, showTimestamps: true)
        result.language = spoken?.rawValue
        result.unheardSpans = unheard
        return result
    }

    /// Transcribes one block. A window that fills its text limit loses its end, so it is repeated in shorter pieces.
    private func transcribe(
        _ audio: [Float], models: CoherePipeline.LoadedModels, language: CohereAsrConfig.Language?, style: TranscriptStyle
    ) async throws -> CoherePipeline.TranscriptionResult {
        let output = try await pipeline.transcribeLong(
            audio: audio, models: models, language: language, transcriptMode: style.cohereMode, skipSilentWindows: true,
            maxConcurrency: Self.parallelWindows)
        guard output.cappedWindows > 0 else { return output }
        AppLogger.shared.log("Cohere: \(output.cappedWindows) window(s) hit the text limit; retrying", category: .transcription)
        return try await pipeline.transcribeLong(
            audio: audio, models: models, language: language, transcriptMode: style.cohereMode,
            chunking: .pauseAligned(maxSeconds: 20), skipSilentWindows: true, maxConcurrency: Self.parallelWindows)
    }

    // MARK: - Texto

    static func detectLanguage(of text: String) -> CohereAsrConfig.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = CohereAsrConfig.Language.allCases.map {
            $0 == .chinese ? .simplifiedChinese : NLLanguage(rawValue: $0.rawValue)
        }
        recognizer.processString(text)
        return recognizer.dominantLanguage.flatMap { CohereAsrConfig.Language(rawValue: String($0.rawValue.prefix(2))) }
    }

    /// The timed words; without times, the whole text as one word that lasts the block.
    static func words(
        from output: CoherePipeline.TranscriptionResult, duration: TimeInterval
    ) -> [WordSentenceGrouping.TimedWord] {
        if let timings = output.wordTimings, !timings.isEmpty {
            // Its confidence comes from the aligner and is low for every word, so it says nothing.
            return withoutRepeats(timings.map { .init(start: $0.startTime, end: $0.endTime, text: $0.word) })
        }
        let text = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? [] : [.init(start: 0, end: duration, text: text)]
    }
    /// Two windows can write the words that both heard. The first half of them is kept from one, and the second from the other.
    static func withoutRepeats(_ words: [WordSentenceGrouping.TimedWord]) -> [WordSentenceGrouping.TimedWord] {
        var kept: [WordSentenceGrouping.TimedWord] = []
        var written: TimeInterval?
        for word in words {
            if let last = kept.last, word.start < last.start {
                let middle = (word.start + last.end) / 2
                while let last = kept.last, last.start >= middle { kept.removeLast() }
                written = kept.last?.end
            }
            if let end = written, (word.start + word.end) / 2 < end { continue }
            written = nil
            kept.append(word)
        }
        return kept
    }
}
