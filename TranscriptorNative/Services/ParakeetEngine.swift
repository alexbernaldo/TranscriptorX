import Foundation
import AVFoundation
import CoreML
import FluidAudio
import NaturalLanguage

/// Bloquea la red de FluidAudio salvo durante una descarga que ha pedido el usuario.
///
/// FluidAudio descarga por su cuenta cuando falta un archivo (`downloadAndLoad`, `loadModels`
/// con recuperación, reparación del tokenizer…). Con `ModelHub.offlineMode` activado esas rutas
/// lanzan `networkDisabled` / `modelMissing` en lugar de conectarse. Solo `withUserDownload`
/// lo abre, y únicamente mientras dura la descarga explícita.
enum FluidNetworkGate {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var permits = 0

    /// Se llama al arrancar, antes de tocar cualquier cargador de FluidAudio.
    static func lockDown() {
        lock.lock(); defer { lock.unlock() }
        if permits == 0 { ModelHub.offlineMode = true }
    }

    static func withUserDownload<T>(_ body: () async throws -> T) async rethrows -> T {
        lock.lock(); permits += 1; ModelHub.offlineMode = false; lock.unlock()
        AppLogger.shared.log("FluidAudio network opened for a user download", category: .model)
        defer {
            lock.lock(); permits -= 1
            if permits == 0 { ModelHub.offlineMode = true }
            lock.unlock()
            AppLogger.shared.log("FluidAudio network closed", category: .model)
        }
        return try await body()
    }
}

/// Motor de transcripción local basado en NVIDIA Parakeet (TDT 0.6B) sobre CoreML y Neural Engine vía FluidAudio.
actor ParakeetEngine {
    static let shared = ParakeetEngine()

    enum ParakeetError: LocalizedError {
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

    private var currentVersion: AsrModelVersion?
    private var currentModels: AsrModels?
    private var currentManager: AsrManager?
    private var loading: (version: AsrModelVersion, task: Task<AsrModels, Error>)?

    /// Los audios más cortos se transcriben desde la memoria, sin archivo intermedio.
    private static let inMemoryLimit: TimeInterval = 60

    private init() {
        Task { @MainActor in
            ModelMemoryManager.shared.registerUnloadHandler { [weak self] in
                await self?.cleanup(keeping: $0)
            }
        }
    }

    // MARK: - Versión del modelo

    static func asrModelVersion(for modelId: String) -> AsrModelVersion? {
        switch modelId {
        case "parakeet-tdt-0.6b-v3": return .v3
        case "parakeet-tdt-0.6b-v2": return .v2
        case "parakeet-ultra": return .ultra
        case "parakeet-redux": return .redux
        default: return nil
        }
    }

    static func modelId(for version: AsrModelVersion) -> String {
        switch version {
        case .v2: return "parakeet-tdt-0.6b-v2"
        case .ultra: return "parakeet-ultra"
        case .redux: return "parakeet-redux"
        default: return "parakeet-tdt-0.6b-v3"
        }
    }

    /// Parakeet no informa del idioma: se deduce del texto con NaturalLanguage, en este Mac.
    static func detectLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = ModelCatalog.languagesParakeetV3.map { NLLanguage(rawValue: $0) }
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }

    // MARK: - Soporte de plataforma y versión

    static func checkPlatformSupport(for version: AsrModelVersion) throws {
        if version == .redux {
            let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
            guard major >= 15 else {
                throw ParakeetError.unsupportedPlatform(TXL.t("error.mini.macos", "Mini necesita macOS 15 o posterior."))
            }
        }
    }

    // MARK: - Descarga y carga

    func isDownloaded(version: AsrModelVersion) -> Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: version), version: version)
    }

    func download(
        version: AsrModelVersion,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try Self.checkPlatformSupport(for: version)
        try await FluidNetworkGate.withUserDownload {
            _ = try await AsrModels.download(
                version: version,
                progressHandler: { p in
                    progress(p.fractionCompleted)
                }
            )
        }
        ModelStorageService.shared.notifyChanged()
    }

    func loadManager(
        for version: AsrModelVersion,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AsrManager {
        if let currentManager, currentVersion == version {
            return currentManager
        }

        try Self.checkPlatformSupport(for: version)

        let handler: ProgressHandler? = progress.map { cb in
            { @Sendable p in cb(p.fractionCompleted) }
        }

        // Nunca descarga aquí: sin archivos, error y la UI ofrece «Descargar».
        guard isDownloaded(version: version) else {
            throw ParakeetError.modelNotFound(Self.modelId(for: version))
        }
        // Puede que ya lo esté cargando otro: el atajo de dictado y la preparación, por ejemplo.
        if let loading, loading.version == version {
            _ = try await loading.task.value
            if let currentManager, currentVersion == version { return currentManager }
        }
        await cleanup()
        let task = Task { try await AsrModels.loadFromCache(version: version, progressHandler: handler) }
        loading = (version, task)
        defer { if loading?.version == version { loading = nil } }
        let models = try await task.value
        if let currentManager, currentVersion == version { return currentManager }

        let manager = AsrManager(config: .default, models: models)
        self.currentVersion = version
        self.currentModels = models
        self.currentManager = manager

        return manager
    }

    /// Carga el modelo y lo ejecuta una vez, para que el primer uso real no espere.
    func prepare(_ modelId: String) async throws {
        guard let version = Self.asrModelVersion(for: modelId) else { throw ParakeetError.unsupportedModel(modelId) }
        guard currentVersion != version || currentManager == nil else { return }
        let manager = try await loadManager(for: version)
        _ = try await Self.transcribe(
            [Float](repeating: 0, count: AudioLoader.speechSampleRate), with: manager, language: nil)
    }

    /// Parakeet rechaza los audios muy cortos: se completan con silencio hasta un segundo.
    private static func transcribe(_ samples: [Float], with manager: AsrManager, language: Language?) async throws -> ASRResult {
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let missing = max(0, AudioLoader.speechSampleRate - samples.count)
        return try await manager.transcribe(
            samples + [Float](repeating: 0, count: missing), decoderState: &state, language: language)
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
        guard let version = Self.asrModelVersion(for: modelId) else {
            throw ParakeetError.unsupportedModel(modelId)
        }
        let samples = audio.samples

        // Carga o reutilización del motor ASR
        onPhase?(.loadingModel)
        let manager = try await loadManager(for: version)

        onPhase?(.transcribing)
        onProgress(0)

        // Tarea de escucha de progreso interno
        let progressTask = Task { [weak manager] in
            guard let manager else { return }
            do {
                for try await p in await manager.transcriptionProgressStream {
                    onProgress(p)
                }
            } catch {}
        }

        let terms = settings.terms
        await manager.setCustomVocabulary(terms.map { CustomVocabularyTerm(text: $0) })

        // Ejecución de transcripción
        let asrLanguage: Language? = (settings.language != "auto" && !settings.language.isEmpty)
            ? Language(rawValue: settings.language)
            : nil

        let asrResult: ASRResult
        do {
            if Double(samples.count) < Self.inMemoryLimit * Double(AudioLoader.speechSampleRate) {
                asrResult = try await Self.transcribe(samples, with: manager, language: asrLanguage)
            } else {
                var decoderState = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
                asrResult = try await manager.transcribeDiskBacked(audio.url, decoderState: &decoderState, language: asrLanguage)
            }
        } catch {
            progressTask.cancel()
            try Task.checkCancellation()
            throw ParakeetError.transcriptionFailed(error.localizedDescription)
        }
        progressTask.cancel()

        // Palabras con tiempos, segunda escucha y segmentos
        let spoken = asrLanguage?.rawValue ?? Self.detectLanguage(of: asrResult.text) ?? settings.language
        let assembled = try await TranscriptAssembler.assemble(
            Self.words(from: asrResult), audio: audio,
            language: spoken, style: settings.transcriptStyle ?? .clean, terms: terms
        ) { samples in
            Self.words(from: try await Self.transcribe(samples, with: manager, language: asrLanguage))
        }
        let segments = assembled.segments

        // Notificación de segmentos en vivo si la UI escucha
        for seg in segments {
            onSegment?(TranscriptionService.LiveSegment(startTime: seg.startTime, endTime: seg.endTime, text: seg.text))
        }

        var result = TranscriptionResult(segments: segments, showTimestamps: true)
        result.language = SpokenLanguages.base(spoken)
        result.unheardSpans = assembled.unheard
        return result
    }

    // MARK: - Palabras

    /// Cada palabra tiene la seguridad de su token menos seguro, sin contar la puntuación.
    static func words(from result: ASRResult) -> [WordSentenceGrouping.TimedWord] {
        let tokens = result.tokenTimings ?? []
        let words = buildWordTimings(from: tokens)
        guard !words.isEmpty else {
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [.init(start: 0, end: max(0.1, result.duration), text: text)]
        }
        let spoken = tokens.filter { $0.token.contains { $0.isLetter || $0.isNumber } }
        var next = 0
        return words.map { word in
            while next < spoken.count, spoken[next].startTime < word.startTime { next += 1 }
            var confidence: Float?
            while next < spoken.count, spoken[next].endTime <= word.endTime {
                confidence = min(confidence ?? 1, spoken[next].confidence)
                next += 1
            }
            return .init(start: word.startTime, end: word.endTime, text: word.word, confidence: confidence)
        }
    }

    // MARK: - Liberación de recursos

    func cleanup(keeping modelId: String? = nil) async {
        if let currentVersion, let modelId, Self.modelId(for: currentVersion) == modelId { return }
        await currentManager?.cleanup()
        currentManager = nil
        currentModels = nil
        currentVersion = nil
    }
}
