import Foundation
import AVFoundation
import CoreML
import FluidAudio

/// Motor de transcripción en tiempo real y streaming basado en NVIDIA Nemotron 0.6B sobre CoreML y Neural Engine vía FluidAudio.
actor NemotronStreamingEngine {
    static let shared = NemotronStreamingEngine()

    enum NemotronError: LocalizedError {
        case unsupportedModel(String)
        case unsupportedPlatform(String)
        case transcriptionFailed(String)
        case modelNotFound(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedModel(let id):
                return TXL.f("engine.error.unsupportedModel", "La app no puede usar el modelo %@.", id)
            case .unsupportedPlatform(let reason):
                return reason
            case .transcriptionFailed(let detail):
                return TXL.f("engine.error.failed", "La transcripción ha fallado: %@", detail)
            case .modelNotFound(let id):
                return TXL.f("engine.error.notDownloaded", "%@ no está descargado.", ModelCatalog.formattedName(for: id))
            }
        }
    }

    static let multilingualId = "nemotron-streaming-multilingual-0.6b"
    static let englishId = "nemotron-streaming-en-0.6b"

    private var currentModelId: String?
    private var currentChunkMs: Int?
    private var currentVariantDir: URL?
    private var currentMultilingualManager: StreamingNemotronMultilingualAsrManager?
    private var currentEnglishManager: StreamingNemotronAsrManager?
    /// The multilingual model in memory, for more than one voice at once.
    private var shared: SharedNemotronMultilingualModels?
    /// The second voice of a meeting.
    private var secondVoice: LiveManager?

    /// One voice that is written while it is heard.
    private enum LiveManager {
        case multilingual(StreamingNemotronMultilingualAsrManager)
        case english(StreamingNemotronAsrManager)

        func process(_ buffer: AVAudioPCMBuffer) async throws {
            switch self {
            case .multilingual(let manager): _ = try await manager.process(samples: buffer.toFloatArray())
            case .english(let manager): _ = try await manager.process(audioBuffer: buffer)
            }
        }

        var partial: LiveVoice {
            get async {
                switch self {
                case .multilingual(let manager): return LiveVoice(await manager.getPartialTranscript(), await manager.getTokenTimings())
                case .english(let manager): return LiveVoice(await manager.getPartialTranscript(), await manager.getTokenTimings())
                }
            }
        }

        func finish() async throws -> LiveVoice {
            switch self {
            case .multilingual(let manager):
                let (text, timings) = try await manager.finishWithTokenTimings()
                return LiveVoice(text, timings)
            case .english(let manager):
                let (text, timings) = try await manager.finishWithTokenTimings()
                return LiveVoice(text, timings)
            }
        }

        func reset() async {
            switch self {
            case .multilingual(let manager): await manager.reset()
            case .english(let manager): await manager.reset()
            }
        }
    }

    /// What a voice has said until now, with the moment of each word.
    struct LiveVoice {
        var text = ""
        private var timings: [TokenTiming] = []

        init() {}

        fileprivate init(_ text: String, _ timings: [TokenTiming]) { (self.text, self.timings) = (text, timings) }

        var words: [WordSentenceGrouping.TimedWord] {
            buildWordTimings(from: timings).map { .init(start: $0.startTime, end: $0.endTime, text: $0.word) }
        }
    }

    private init() {
        Task { @MainActor in
            ModelMemoryManager.shared.registerUnloadHandler { [weak self] _ in
                await self?.cleanup()
            }
        }
    }

    // MARK: - Soporte de plataforma

    static func checkPlatformSupport() throws {
        guard SystemInfo.isAppleSilicon else {
            throw NemotronError.unsupportedPlatform(
                TXL.t("engine.error.intel", "Este modelo necesita un Mac con Apple Silicon.")
            )
        }
    }

    // MARK: - Variantes en disco

    /// Tramos que ofrece cada modelo (el inglés no tiene 4480 ms).
    static func supportedChunks(modelId: String) -> [Int] {
        modelId == englishId ? [560, 1120, 2240] : [560, 1120, 2240, 4480]
    }

    private static var modelsBaseDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FluidAudio/Models", isDirectory: true)
    }

    /// Carpetas posibles de un modelo y tramo en la caché de FluidAudio.
    /// Multilingüe: `nemotron-multilingual/{latin|multilingual}/<tramo>ms`; inglés: `nemotron-streaming/<tramo>ms`.
    static func variantDirectories(modelId: String, chunkMs: Int) -> [URL] {
        switch modelId {
        case multilingualId:
            let repo = modelsBaseDir.appendingPathComponent(Repo.nemotronMultilingual.folderName)
            return ["multilingual", "latin"].map { repo.appendingPathComponent("\($0)/\(chunkMs)ms") }
        case englishId:
            guard let size = NemotronChunkSize(rawValue: chunkMs) else { return [] }
            return [modelsBaseDir.appendingPathComponent(size.repo.folderName)]
        default:
            return []
        }
    }

    /// Variante descargada para el idioma (la de alfabeto latino, más ligera, si existe), o `nil`.
    static func installedVariant(modelId: String, chunkMs: Int, language: String? = nil) -> URL? {
        let fm = FileManager.default
        let candidates = variantDirectories(modelId: modelId, chunkMs: chunkMs).filter { dir in
            if modelId == englishId {
                return fm.fileExists(atPath: dir.appendingPathComponent("encoder/encoder_int8.mlmodelc").path)
                    && fm.fileExists(atPath: dir.appendingPathComponent(ModelNames.NemotronStreaming.tokenizer).path)
            }
            return fm.fileExists(atPath: dir.appendingPathComponent(ModelNames.NemotronMultilingualStreaming.metadata).path)
        }
        if let language, StreamingNemotronMultilingualAsrManager.languageDirectory(for: language) == "latin",
           let latin = candidates.first(where: { $0.path.contains("/latin/") }) {
            return latin
        }
        return candidates.first { !$0.path.contains("/latin/") } ?? (language == nil ? candidates.first : nil)
    }

    func isDownloaded(modelId: String, chunkMs: Int) -> Bool {
        Self.installedVariant(modelId: modelId, chunkMs: chunkMs) != nil
    }

    // MARK: - Descarga (solo por acción del usuario)

    /// Descarga el tramo elegido. El multilingüe baja la variante completa, que cubre sus 8 idiomas.
    func download(
        modelId: String,
        chunkMs: Int,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try Self.checkPlatformSupport()
        let progressHandler: ProgressHandler = { p in progress(p.fractionCompleted) }
        try await FluidNetworkGate.withUserDownload {
            switch modelId {
            case Self.multilingualId:
                _ = try await StreamingNemotronMultilingualAsrManager.downloadVariant(
                    languageCode: "auto", chunkMs: chunkMs, progressHandler: progressHandler)
            case Self.englishId:
                let size = NemotronChunkSize(rawValue: chunkMs) ?? .ms2240
                let manager = StreamingNemotronAsrManager(requestedChunkSize: size)
                try await manager.loadModels(progressHandler: progressHandler)
                await manager.cleanup()
            default:
                throw NemotronError.unsupportedModel(modelId)
            }
        }
        ModelStorageService.shared.notifyChanged()
    }

    // MARK: - Carga (nunca descarga)

    private func loadMultilingual(language: String, chunkMs: Int) async throws -> StreamingNemotronMultilingualAsrManager {
        try Self.checkPlatformSupport()
        guard let dir = Self.installedVariant(modelId: Self.multilingualId, chunkMs: chunkMs, language: language) else {
            throw NemotronError.modelNotFound(Self.multilingualId)
        }
        let hint = language == "auto" ? nil : language
        if let current = currentMultilingualManager, currentVariantDir == dir {
            await current.setLanguage(hint)
            return current
        }
        await cleanup()
        let manager = StreamingNemotronMultilingualAsrManager()
        do {
            let models = try await StreamingNemotronMultilingualAsrManager.preloadShared(from: dir)
            try await manager.loadFromShared(models)
            shared = models
        } catch {
            AppLogger.shared.log("The live model cannot hear two voices: \(error.localizedDescription)", level: .warning, category: .model)
            try await manager.loadModels(from: dir)
        }
        await manager.setLanguage(hint)
        currentModelId = Self.multilingualId
        currentChunkMs = chunkMs
        currentVariantDir = dir
        currentMultilingualManager = manager
        return manager
    }

    private func loadEnglish(chunkMs: Int) async throws -> StreamingNemotronAsrManager {
        try Self.checkPlatformSupport()
        guard let dir = Self.installedVariant(modelId: Self.englishId, chunkMs: chunkMs) else {
            throw NemotronError.modelNotFound(Self.englishId)
        }
        if let current = currentEnglishManager, currentVariantDir == dir { return current }
        await cleanup()
        let manager = StreamingNemotronAsrManager(requestedChunkSize: NemotronChunkSize(rawValue: chunkMs))
        try await manager.loadModels(from: dir)
        currentModelId = Self.englishId
        currentChunkMs = chunkMs
        currentVariantDir = dir
        currentEnglishManager = manager
        return manager
    }

    // MARK: - Sesión en vivo (grabación)

    private var liveModelId: String?
    private var liveVoices: [LiveManager] = []

    /// Prepara una sesión en vivo. Lanza `modelNotFound` si el tramo elegido no está descargado.
    /// - Parameter voices: two for a meeting, so that nobody covers the other
    /// - Returns: how many it can hear
    @discardableResult
    func startLiveSession(modelId: String, language: String, chunkMs: Int, voices: Int = 1) async throws -> Int {
        await ModelMemoryManager.shared.beginUse(modelId)
        do {
            if modelId == Self.englishId {
                liveVoices = [.english(try await loadEnglish(chunkMs: chunkMs))]
            } else {
                liveVoices = [.multilingual(try await loadMultilingual(language: language, chunkMs: chunkMs))]
            }
        } catch {
            await ModelMemoryManager.shared.endUse(modelId)
            throw error
        }
        if voices > 1, let second = await makeSecondVoice(language: language, chunkMs: chunkMs) { liveVoices.append(second) }
        for voice in liveVoices { await voice.reset() }
        liveModelId = modelId
        return liveVoices.count
    }

    private func makeSecondVoice(language: String, chunkMs: Int) async -> LiveManager? {
        do {
            if let shared {
                let manager: StreamingNemotronMultilingualAsrManager
                if case .multilingual(let current) = secondVoice {
                    manager = current
                } else {
                    manager = StreamingNemotronMultilingualAsrManager()
                    try await manager.loadFromShared(shared)
                }
                await manager.setLanguage(language == "auto" ? nil : language)
                secondVoice = .multilingual(manager)
            } else if currentEnglishManager != nil, let folder = currentVariantDir, secondVoice == nil {
                let manager = StreamingNemotronAsrManager(requestedChunkSize: NemotronChunkSize(rawValue: chunkMs))
                try await manager.loadModels(from: folder)
                secondVoice = .english(manager)
            }
        } catch {
            AppLogger.shared.logError(error, context: "Second live voice", category: .recording)
        }
        return secondVoice
    }

    /// Añade audio de una voz y devuelve lo que ha dicho desde el principio de la sesión.
    func feed(_ buffer: AVAudioPCMBuffer, voice: Int = 0) async throws -> LiveVoice {
        guard let liveModelId, liveVoices.indices.contains(voice) else { return LiveVoice() }
        await ModelMemoryManager.shared.notifyModelInUse(liveModelId)
        let manager = liveVoices[voice]
        try await manager.process(buffer)
        return await manager.partial
    }

    /// Cierra la sesión y devuelve el texto final de cada voz (el modelo sigue en memoria hasta que lo libere el gestor).
    @discardableResult
    func endLiveSession() async -> [LiveVoice] {
        guard let activeId = liveModelId else { return [] }
        liveModelId = nil
        var said: [LiveVoice] = []
        for voice in liveVoices {
            do {
                said.append(try await voice.finish())
            } catch {
                AppLogger.shared.logError(error, context: "End of the live text", category: .recording)
                said.append(await voice.partial)
            }
            await voice.reset()
        }
        liveVoices = []
        await ModelMemoryManager.shared.endUse(activeId)
        return said
    }

    // MARK: - Transcripción

    func transcribe(
        _ samples: [Float],
        modelId: String,
        settings: TranscriptionSettings,
        chunkMs: Int = 2240,
        onProgress: @escaping (Double) -> Void,
        onSegment: ((TranscriptionService.LiveSegment) -> Void)? = nil,
        onPhase: ((JobPhase) -> Void)? = nil
    ) async throws -> TranscriptionResult {
        try Self.checkPlatformSupport()
        onPhase?(.loadingModel)
        let rate = AudioLoader.speechSampleRate
        /// Lote de lectura: dos trozos del modelo.
        let blockCount = 2 * chunkMs * rate / 1000

        var finalTranscript = ""
        var rawTimings: [TokenTiming] = []
        var emitted = ""
        /// Texto nuevo respecto a lo ya emitido (el gestor devuelve la transcripción acumulada).
        func delta(_ partial: String) -> String {
            defer { emitted = partial }
            guard partial.hasPrefix(emitted) else { return partial }
            return String(partial.dropFirst(emitted.count)).trimmingCharacters(in: .whitespaces)
        }

        onPhase?(.transcribing)

        /// Pasa el audio por lotes y muestra el texto según llega.
        func feed(process: ([Float]) async throws -> Void, partial: () async -> String) async throws {
            for start in stride(from: 0, to: samples.count, by: blockCount) {
                try Task.checkCancellation()
                let end = min(start + blockCount, samples.count)
                try await process(Array(samples[start..<end]))
                onProgress(Double(end) / Double(samples.count))
                let text = delta(await partial())
                guard !text.isEmpty else { continue }
                onSegment?(.init(startTime: Double(start) / Double(rate), endTime: Double(end) / Double(rate), text: text))
                Task { @MainActor in LiveCaptionCenter.shared.emitLiveSegment(text) }
            }
        }

        if modelId == Self.multilingualId {
            let manager = try await loadMultilingual(
                language: settings.language.isEmpty ? "auto" : settings.language, chunkMs: chunkMs)
            try await feed(process: { _ = try await manager.process(samples: $0) }, partial: { await manager.getPartialTranscript() })
            let output = try await manager.finishWithTokenTimings()
            finalTranscript = output.text
            rawTimings = output.timings
            await manager.reset()
        } else {
            let manager = try await loadEnglish(chunkMs: chunkMs)
            try await feed(process: { _ = try await manager.process(audioBuffer: try Self.buffer($0)) }, partial: { await manager.getPartialTranscript() })
            let output = try await manager.finishWithTokenTimings()
            finalTranscript = output.text
            rawTimings = output.timings
            await manager.reset()
        }

        let segments = buildSegments(
            from: finalTranscript, timings: rawTimings, duration: Double(samples.count) / Double(rate), language: settings.language)

        return TranscriptionResult(segments: segments, showTimestamps: true)
    }

    private static func buffer(_ samples: [Float]) throws -> AVAudioPCMBuffer {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(AudioLoader.speechSampleRate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw PreprocessorError.emptyAudioFile }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        return buffer
    }

    // MARK: - Construcción de segmentos

    private func buildSegments(from text: String, timings: [TokenTiming], duration: Double, language: String = "auto") -> [TranscriptionSegment] {
        let wordTimings = buildWordTimings(from: timings)

        guard !wordTimings.isEmpty else {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            return [
                TranscriptionSegment(
                    startTime: 0,
                    endTime: max(0.1, duration),
                    text: trimmed,
                    words: nil
                )
            ]
        }

        let timedWords = wordTimings.map {
            WordSentenceGrouping.TimedWord(
                start: $0.startTime,
                end: $0.endTime,
                text: $0.word
            )
        }
        return WordSentenceGrouping.segments(from: timedWords, language: language)
    }

    // MARK: - Liberación de recursos

    func cleanup() async {
        await currentMultilingualManager?.cleanup()
        await currentEnglishManager?.cleanup()
        switch secondVoice {
        case .multilingual(let manager): await manager.cleanup()
        case .english(let manager): await manager.cleanup()
        case nil: break
        }
        (shared, secondVoice, liveVoices) = (nil, nil, [])
        currentMultilingualManager = nil
        currentEnglishManager = nil
        currentModelId = nil
        currentChunkMs = nil
        currentVariantDir = nil
        liveModelId = nil
    }
}
