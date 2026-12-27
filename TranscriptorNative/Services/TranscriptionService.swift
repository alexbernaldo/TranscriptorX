import Foundation
import os

/// Models of whisper.cpp and the entry point to every engine.
///
/// whisper.cpp uses the Core ML encoder on its own when it is next to the model:
/// `ggml-{model}-encoder.mlmodelc`. To turn it off, the folder is renamed with `.off`.
class TranscriptionService: NSObject {
    static let shared = TranscriptionService()
    
    // Paths
    private let appSupportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Transcriptor")
    
    private var modelsDir: URL {
        appSupportDir.appendingPathComponent("whisper.cpp/models")
    }
    
    // Download state
    private var downloadProgress: ((Double) -> Void)?
    /// Bytes received / expected for the active download (real values from URLSession).
    var downloadBytesProgress: ((Int64, Int64) -> Void)?
    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private var downloadDestination: URL?
    private var activeDownloadTask: URLSessionDownloadTask?
    
    /// Cancels the model download in progress, if any. The awaiting call throws `CancellationError`.
    func cancelActiveDownload() {
        activeDownloadTask?.cancel()
    }
    
    // URLSession for downloads - will be set up with self as delegate
    private var downloadSession: URLSession!
    
    private override init() {
        super.init()
        // Create session with self as delegate
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 14400 // 4 hours for large models
        config.waitsForConnectivity = true
        downloadSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        
        // Create models directory if needed
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
    }
    
    // MARK: - Available Models
    
    struct WhisperModel: Identifiable {
        let id: String
        let name: String
        let filename: String
        let downloadURL: String
        let size: String
        let coreMLSupported: Bool
        let coreMLSize: String?
        
        /// CoreML encoder folder name (e.g., "ggml-base-encoder.mlmodelc")
        var coreMLFolderName: String {
            let baseName = filename.replacingOccurrences(of: ".bin", with: "")
            return "\(baseName)-encoder.mlmodelc"
        }
        
        /// CoreML download URL
        var coreMLDownloadURL: String {
            "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(coreMLFolderName).zip"
        }
        
        var isDownloaded: Bool {
            let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Transcriptor/whisper.cpp/models/\(filename)")
            return FileManager.default.fileExists(atPath: path.path)
        }
    }
    
    // Vista derivada de ModelCatalog (única fuente de verdad)
    static var availableModels: [WhisperModel] {
        ModelCatalog.all.filter { $0.engine == .whisper }.map { desc in
            WhisperModel(
                id: desc.id,
                name: desc.displayName,
                filename: "ggml-\(desc.id).bin",
                downloadURL: "https://huggingface.co/\(desc.sourceRepo)/resolve/main/ggml-\(desc.id).bin",
                size: ModelStorageService.shared.displaySize(for: desc.id),
                coreMLSupported: desc.sourceRepo == "ggerganov/whisper.cpp",
                coreMLSize: ""
            )
        }
    }
    
    // MARK: - Model Management
    
    func getModelPath(for modelId: String) -> URL? {
        guard let model = Self.availableModels.first(where: { $0.id == modelId }) else {
            return nil
        }
        return modelsDir.appendingPathComponent(model.filename)
    }
    
    func isModelDownloaded(_ modelId: String) -> Bool {
        if let descriptor = ModelCatalog.descriptor(id: modelId),
           descriptor.engine != .whisper {
            return ModelStorageService.shared.isDownloaded(modelId)
        }
        guard let path = getModelPath(for: modelId) else {
            print("DEBUG: isModelDownloaded - model '\(modelId)' not found in available models")
            return false
        }
        let exists = FileManager.default.fileExists(atPath: path.path)
        print("DEBUG: isModelDownloaded - model '\(modelId)' at \(path.path) exists: \(exists)")
        return exists
    }
    
    func downloadModel(_ modelId: String, progress: @escaping (Double) -> Void) async throws {
        if let descriptor = ModelCatalog.descriptor(id: modelId) {
            if descriptor.engine == .parakeet {
                guard let version = ParakeetEngine.asrModelVersion(for: modelId) else {
                    throw TranscriptionError.modelNotFound
                }
                try await ParakeetEngine.shared.download(version: version, progress: progress)
                return
            } else if descriptor.engine == .nemotron {
                try await NemotronStreamingEngine.shared.download(
                    modelId: modelId, chunkMs: ModelEngineSettings.nemotronChunkMs(for: modelId), progress: progress)
                return
            } else if descriptor.engine == .cohere {
                try await CohereEngine.shared.download(modelId, progress: progress)
                return
            } else if descriptor.engine == .omnilingual {
                try await OmnilingualEngine.shared.download(progress: progress)
                return
            }
        }
        guard let model = Self.availableModels.first(where: { $0.id == modelId }) else {
            throw TranscriptionError.modelNotFound
        }
        
        guard let url = URL(string: model.downloadURL) else {
            throw TranscriptionError.invalidURL
        }
        
        // Ensure models directory exists
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        
        let destinationPath = modelsDir.appendingPathComponent(model.filename)
        
        // If already exists, return
        if FileManager.default.fileExists(atPath: destinationPath.path) {
            progress(1.0)
            return
        }
        
        // Store progress callback and destination
        self.downloadProgress = progress
        self.downloadDestination = destinationPath
        
        // Use continuation for async/await with delegate
        let tempURL: URL = try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            let request = URLRequest(url: url)
            let task = downloadSession.downloadTask(with: request)
            self.activeDownloadTask = task
            task.resume()
            
            print("DEBUG: Started download for \(model.filename) from \(url)")
        }
        
        // Move file to final destination
        if FileManager.default.fileExists(atPath: destinationPath.path) {
            try FileManager.default.removeItem(at: destinationPath)
        }
        
        try FileManager.default.moveItem(at: tempURL, to: destinationPath)
        print("DEBUG: Model saved to \(destinationPath.path)")
        
        // Ensure final progress 100%
        DispatchQueue.main.async {
            progress(1.0)
        }
        
        // Cleanup
        self.downloadProgress = nil
        self.downloadContinuation = nil
        self.downloadDestination = nil
        self.activeDownloadTask = nil
    }
    
    // MARK: - CoreML Management
    
    /// Check if a model supports CoreML acceleration
    func isCoreMLSupported(for modelId: String) -> Bool {
        guard let model = Self.availableModels.first(where: { $0.id == modelId }) else {
            return false
        }
        return model.coreMLSupported
    }
    
    /// Get CoreML encoder folder path (active state)
    private func coreMLPath(for modelId: String) -> URL? {
        guard let model = Self.availableModels.first(where: { $0.id == modelId }) else {
            return nil
        }
        return modelsDir.appendingPathComponent(model.coreMLFolderName)
    }
    
    /// Get CoreML encoder folder path (disabled state with .off suffix)
    private func coreMLDisabledPath(for modelId: String) -> URL? {
        guard let model = Self.availableModels.first(where: { $0.id == modelId }) else {
            return nil
        }
        return modelsDir.appendingPathComponent(model.coreMLFolderName + ".off")
    }
    
    /// Check CoreML status for a model
    enum CoreMLStatus {
        case notSupported           // Model doesn't support CoreML
        case notDownloaded          // CoreML not downloaded yet
        case ready                  // CoreML downloaded and active
        case disabled               // CoreML downloaded but renamed to .off
    }
    
    func getCoreMLStatus(for modelId: String) -> CoreMLStatus {
        guard let model = Self.availableModels.first(where: { $0.id == modelId }) else {
            return .notSupported
        }
        
        guard model.coreMLSupported else {
            return .notSupported
        }
        
        guard let activePath = coreMLPath(for: modelId),
              let disabledPath = coreMLDisabledPath(for: modelId) else {
            return .notSupported
        }
        
        if FileManager.default.fileExists(atPath: activePath.path) {
            return .ready
        } else if FileManager.default.fileExists(atPath: disabledPath.path) {
            return .disabled
        } else {
            return .notDownloaded
        }
    }
    
    /// Get CoreML size for display
    func getCoreMLSize(for modelId: String) -> String? {
        guard let model = Self.availableModels.first(where: { $0.id == modelId }) else {
            return nil
        }
        return model.coreMLSize
    }
    
    /// Enable CoreML by renaming .off folder back to original name
    func enableCoreML(for modelId: String) throws {
        guard let activePath = coreMLPath(for: modelId),
              let disabledPath = coreMLDisabledPath(for: modelId) else {
            return
        }
        
        if FileManager.default.fileExists(atPath: disabledPath.path) {
            try FileManager.default.moveItem(at: disabledPath, to: activePath)
            print("DEBUG: CoreML enabled for \(modelId)")
        }
    }
    
    /// Disable CoreML by renaming folder to .off (whisper.cpp won't find it)
    func disableCoreML(for modelId: String) throws {
        guard let activePath = coreMLPath(for: modelId),
              let disabledPath = coreMLDisabledPath(for: modelId) else {
            return
        }
        
        if FileManager.default.fileExists(atPath: activePath.path) {
            // Remove disabled path if exists
            if FileManager.default.fileExists(atPath: disabledPath.path) {
                try FileManager.default.removeItem(at: disabledPath)
            }
            try FileManager.default.moveItem(at: activePath, to: disabledPath)
            print("DEBUG: CoreML disabled for \(modelId)")
        }
    }
    
    /// Download CoreML encoder for a model
    func downloadCoreML(for modelId: String, progress: @escaping (Double) -> Void) async throws {
        guard let model = Self.availableModels.first(where: { $0.id == modelId }),
              model.coreMLSupported else {
            throw TranscriptionError.coreMLNotSupported
        }
        
        guard let downloadURL = URL(string: model.coreMLDownloadURL) else {
            throw TranscriptionError.invalidURL
        }
        
        let destinationPath = modelsDir.appendingPathComponent(model.coreMLFolderName)
        
        // If already exists (active or disabled), just ensure it's active
        if FileManager.default.fileExists(atPath: destinationPath.path) {
            progress(1.0)
            return
        }
        
        // Check if disabled version exists
        let disabledPath = modelsDir.appendingPathComponent(model.coreMLFolderName + ".off")
        if FileManager.default.fileExists(atPath: disabledPath.path) {
            try FileManager.default.moveItem(at: disabledPath, to: destinationPath)
            progress(1.0)
            return
        }
        
        print("DEBUG: Downloading CoreML encoder from \(downloadURL)")
        
        // Store progress callback
        self.downloadProgress = progress
        
        // Download ZIP file
        let zipURL: URL = try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            let request = URLRequest(url: downloadURL)
            let task = downloadSession.downloadTask(with: request)
            task.resume()
        }
        
        print("DEBUG: CoreML ZIP downloaded to \(zipURL.path)")
        
        // Unzip to models directory
        try await unzipCoreML(zipURL: zipURL, destinationFolder: destinationPath)
        
        // Clean up ZIP
        try? FileManager.default.removeItem(at: zipURL)
        
        DispatchQueue.main.async {
            progress(1.0)
        }
        
        self.downloadProgress = nil
        self.downloadContinuation = nil
        
        print("DEBUG: CoreML encoder ready at \(destinationPath.path)")
    }
    
    /// Unzip CoreML encoder
    private func unzipCoreML(zipURL: URL, destinationFolder: URL) async throws {
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        // `ditto` keeps the structure of macOS bundles.
        let result = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-xk", zipURL.path, modelsDir.path])
        guard result.status == 0 else { throw TranscriptionError.coreMLUnzipFailed }
    }
    
    /// Ensure CoreML is ready before transcription (JIT download)
    /// Returns true if CoreML is ready to use, false if fallback needed
    @discardableResult
    func ensureCoreMLReady(
        for modelId: String,
        enabled: Bool,
        onProgress: @escaping (Double) -> Void
    ) async -> Bool {
        guard enabled else { return false }
        
        let status = getCoreMLStatus(for: modelId)
        
        switch status {
        case .notSupported:
            return false
            
        case .ready:
            return true
            
        case .disabled:
            // Re-enable by renaming
            do {
                try enableCoreML(for: modelId)
                return true
            } catch {
                print("DEBUG: Failed to enable CoreML: \(error)")
                return false
            }
            
        case .notDownloaded:
            // JIT download
            do {
                onProgress(0)
                try await downloadCoreML(for: modelId) { progress in
                    DispatchQueue.main.async {
                        onProgress(progress * 0.15)
                    }
                }
                return true
            } catch {
                print("DEBUG: CoreML download failed, using fallback: \(error)")
                return false
            }
        }
    }

    // MARK: - Segment Streaming
    
    /// A segment shown while the rest is transcribed
    struct LiveSegment {
        let startTime: TimeInterval
        let endTime: TimeInterval
        let text: String
    }
    
    // MARK: - Transcription

    /// Opens the audio, transcribes it, says who speaks and cleans the text, the same for every engine.
    /// A meeting with its tracks next to it is transcribed voice by voice. Cancelling the task stops it.
    /// - Parameters:
    ///   - onProgress: share of the transcription already done, from 0 to 1
    ///   - onSegment: called for each segment while the rest is transcribed
    func transcribe(
        file: URL,
        modelId: String,
        settings: TranscriptionSettings,
        onProgress: @escaping (Double) -> Void,
        onSegment: ((LiveSegment) -> Void)? = nil,
        onPhase: ((JobPhase) -> Void)? = nil
    ) async throws -> TranscriptionResult {
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        do {
            if let tracks = try MeetingTracks.split(beside: file, into: workspace) {
                return try await transcribeMeeting(
                    file, microphone: tracks.microphone, system: tracks.system, modelId: modelId, settings: settings,
                    onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
            }
        } catch let error as MeetingTracks.Unreadable {
            AppLogger.shared.logError(error, context: "Meeting tracks not used", category: .transcription)
        }
        return try await transcribeOne(
            file, modelId: modelId, settings: settings, onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
    }

    /// The person at the microphone and the others are transcribed apart, so nothing is lost when they speak at once.
    private func transcribeMeeting(
        _ mix: URL, microphone: URL, system: URL, modelId: String, settings: TranscriptionSettings,
        onProgress: @escaping (Double) -> Void,
        onSegment: ((LiveSegment) -> Void)?,
        onPhase: ((JobPhase) -> Void)?
    ) async throws -> TranscriptionResult {
        // The model stays loaded between the two tracks.
        await ModelMemoryManager.shared.beginUse(modelId)
        defer { Task { @MainActor in await ModelMemoryManager.shared.endUse(modelId) } }
        var settings = settings
        let engine = ModelCatalog.descriptor(id: modelId)?.engine ?? .whisper
        if settings.language == "auto", engine == .whisper,
           let language = try? await WhisperEngine.shared.detectLanguage(file: mix, modelId: modelId) {
            // One of the two may say too little to know it.
            settings.language = language
        }
        try Task.checkCancellation()

        // Several people can speak at each side, and the number is of both together.
        let people = settings.enableDiarization ? settings.speakerCount : nil
        settings.speakerCount = nil
        if people == 1 { settings.enableDiarization = false }
        var own = try await transcribeOne(
            microphone, modelId: modelId, settings: settings, skipsSilence: true,
            onProgress: { onProgress($0 / 2) }, onSegment: onSegment,
            onPhase: { phase in
                // The text of the other side comes after.
                if case .detectingSpeakers = phase { return }
                onPhase?(phase)
            })
        var others = try await transcribeOne(
            system, modelId: modelId, settings: settings, skipsSilence: true,
            onProgress: { onProgress(0.5 + $0 / 2) }, onSegment: onSegment,
            onPhase: { phase in
                // To the job this is still the same transcription.
                if phase == .loadingModel { return }
                if case .preprocessing = phase { return }
                onPhase?(phase)
            })

        let echoDelay = MeetingTranscriptMerger.echoDelay(for: engine)
        if let people, people > 1 {
            // Without the echo, which is of nobody here.
            own.segments = MeetingTranscriptMerger.removingEcho(from: own.segments, of: others.segments, echoDelay: echoDelay)
            try await lookForMore(people, microphone: microphone, system: system, own: &own.segments, others: &others.segments, onPhase: onPhase)
        }
        let merged = MeetingTranscriptMerger.merge(microphone: own.segments, system: others.segments, echoDelay: echoDelay, people: people)
        var result = TranscriptionResult(segments: merged.segments)
        if people == 1 { for index in result.segments.indices { result.segments[index].speaker = 0 } }
        result.language = others.language ?? own.language
        result.speakerDetectionError = others.speakerDetectionError ?? own.speakerDetectionError
        result.failedFilters = AudioFilter.allCases.filter { own.failedFilters.contains($0) || others.failedFilters.contains($0) }
        let unheard = MeetingTranscriptMerger.unheard(
            microphone: own.unheardSpans ?? [], system: others.unheardSpans ?? [], systemSegments: others.segments)
        let isCompared = own.unheardSpans != nil && others.unheardSpans != nil
        result.unheardSpans = isCompared || !unheard.isEmpty ? unheard : nil
        result.speakerNames = people == 1 ? [:] : merged.names
        AppLogger.shared.log(
            "Meeting: \(own.segments.count) segments of the microphone and \(others.segments.count) of the Mac, \(merged.segments.count) kept",
            category: .transcription)
        return result
    }

    /// When fewer people were found than the user says, the side where more is said is heard again for the ones that are missing.
    private func lookForMore(
        _ people: Int, microphone: URL, system: URL, own: inout [TranscriptionSegment], others: inout [TranscriptionSegment], onPhase: ((JobPhase) -> Void)?
    ) async throws {
        func voices(_ track: [TranscriptionSegment]) -> Int { track.isEmpty ? 0 : max(1, MeetingTranscriptMerger.voices(in: track).count) }
        func seconds(_ track: [TranscriptionSegment]) -> TimeInterval { track.reduce(0) { $0 + $1.endTime - $1.startTime } }
        let missing = people - voices(own) - voices(others)
        guard missing > 0, !own.isEmpty || !others.isEmpty else { return }
        let isOwn = seconds(own) > seconds(others), track = isOwn ? own : others
        do {
            let samples = try AudioLoader.samples(from: isOwn ? microphone : system)
            let turns = try await SpeakerDiarizationService.shared.diarize(samples, speakers: voices(track) + missing) { onPhase?(JobPhase($0)) }
            let assigned = SpeakerAssignment.assign(track, turns: turns, isCounted: true)
            if isOwn { own = assigned } else { others = assigned }
        } catch {
            try Task.checkCancellation()
            AppLogger.shared.logError(error, context: "Speakers missing", category: .transcription)
        }
    }

    private func transcribeOne(
        _ file: URL, modelId: String, settings: TranscriptionSettings, skipsSilence: Bool = false,
        onProgress: @escaping (Double) -> Void,
        onSegment: ((LiveSegment) -> Void)?,
        onPhase: ((JobPhase) -> Void)?
    ) async throws -> TranscriptionResult {
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        let engine = ModelCatalog.descriptor(id: modelId)?.engine ?? .whisper
        let audio = try await AudioPreprocessor.prepare(file, settings: settings, in: workspace, onPhase: onPhase)
        defer { audio.speech.cancel() }
        if skipsSilence, let speech = try? await audio.speech.value, speech.isEmpty {
            var silence = TranscriptionResult(segments: [])
            silence.failedFilters = audio.failedFilters
            return silence
        }

        let isWaitingForSpeakers = OSAllocatedUnfairLock(initialState: false)
        let onSpeakers: @Sendable (SpeakerDiarizationService.Progress) -> Void = { update in
            // While the text is being written, the job shows the text.
            guard isWaitingForSpeakers.withLock({ $0 }) else { return }
            onPhase?(JobPhase(update))
        }
        let meanwhile = settings.enableDiarization && PipelinePolicy.identifiesSpeakersMeanwhile(engine)
        async let early = meanwhile ? Self.speakers(in: audio, count: settings.speakerCount, progress: onSpeakers) : nil

        var result = try await transcribe(
            audio, engine: engine, modelId: modelId, settings: settings,
            onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
        result.failedFilters = audio.failedFilters

        if settings.enableDiarization, !result.segments.isEmpty {
            isWaitingForSpeakers.withLock { $0 = true }
            onPhase?(.detectingSpeakers(fraction: nil))
            var speakers = try await early
            if speakers == nil { speakers = try await Self.speakers(in: audio, count: settings.speakerCount, progress: onSpeakers) }
            switch speakers {
            case .success(let turns):
                SpeakerDiarizationService.exportDiagnostics(turns: turns, source: file)
                result.segments = SpeakerAssignment.assign(result.segments, turns: turns, isCounted: settings.speakerCount != nil)
                result.plainText = result.segments.map(\.text).joined(separator: " ")
                AppLogger.shared.log("Speakers identified: \(Set(result.segments.compactMap(\.speaker)).count) in \(turns.count) turns", category: .transcription)
            case .failure(let error):
                // The text is worth keeping without them.
                result.speakerDetectionError = error.localizedDescription
                AppLogger.shared.logError(error, context: "Speaker detection failed", category: .transcription)
            case nil:
                break
            }
        }

        guard let processor = SegmentPostProcessor.current(engine: engine, style: settings.transcriptStyle ?? .clean) else { return result }
        let cleaned = processor.process(result)
        AppLogger.shared.log("Cleanup: kept \(cleaned.segments.count) of \(result.segments.count) segments", level: .info, category: .transcription)
        return cleaned
    }

    private func transcribe(
        _ audio: PreparedAudio, engine: ModelEngineKind, modelId: String, settings: TranscriptionSettings,
        onProgress: @escaping (Double) -> Void,
        onSegment: ((LiveSegment) -> Void)?,
        onPhase: ((JobPhase) -> Void)?
    ) async throws -> TranscriptionResult {
        await ModelMemoryManager.shared.beginUse(modelId)
        defer { Task { @MainActor in await ModelMemoryManager.shared.endUse(modelId) } }
        switch engine {
        case .parakeet:
            return try await ParakeetEngine.shared.transcribe(
                audio, modelId: modelId, settings: settings, onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
        case .cohere:
            return try await CohereEngine.shared.transcribe(
                audio, modelId: modelId, settings: settings, onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
        case .omnilingual:
            return try await OmnilingualEngine.shared.transcribe(
                audio, settings: settings, onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
        case .nemotron:
            return try await NemotronStreamingEngine.shared.transcribe(
                audio.samples, modelId: modelId, settings: settings, chunkMs: ModelEngineSettings.nemotronChunkMs(for: modelId),
                onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
        case .whisper:
            await applyCoreML(settings.useCoreML, to: modelId, onProgress: onProgress)
            return try await WhisperEngine.shared.transcribe(
                audio, modelId: modelId, settings: settings, onProgress: onProgress, onSegment: onSegment, onPhase: onPhase)
        }
    }

    /// Throws only when the task is cancelled.
    private static func speakers(
        in audio: PreparedAudio, count: Int?, progress: @escaping @Sendable (SpeakerDiarizationService.Progress) -> Void
    ) async throws -> Result<[SpeakerTurn], Error> {
        do {
            return .success(try await SpeakerDiarizationService.shared.diarize(audio.samples, speakers: count, progress: progress))
        } catch {
            try Task.checkCancellation()
            return .failure(error)
        }
    }

    /// Leaves the Core ML encoder on or off, as the user chose. Without it, Whisper runs on the GPU.
    private func applyCoreML(_ enabled: Bool, to modelId: String, onProgress: @escaping (Double) -> Void) async {
        guard enabled else {
            do {
                try disableCoreML(for: modelId)
            } catch {
                AppLogger.shared.logError(error, context: "Could not turn off Core ML", category: .model)
            }
            return
        }
        guard isCoreMLSupported(for: modelId) else { return }
        await ensureCoreMLReady(for: modelId, enabled: true, onProgress: onProgress)
    }
}

// MARK: - Errors

enum TranscriptionError: LocalizedError {
    case modelNotFound
    case invalidURL
    case cancelled
    case uploadFailed
    case invalidResponse
    case serverError(String)
    case downloadFailed(String)
    case coreMLNotSupported
    case coreMLUnzipFailed

    private var isSpanishUI: Bool {
        UserDefaults.standard.string(forKey: "app_ui_language") == "es"
    }

    private func localized(_ spanish: String, _ english: String) -> String {
        isSpanishUI ? spanish : english
    }
    
    var errorDescription: String? {
        switch self {
        case .modelNotFound:
            return localized("Modelo no encontrado. Descarga un modelo primero.", "Model not found. Download a model first.")
        case .invalidURL:
            return localized("URL de descarga inválida", "Invalid download URL")
        case .cancelled:
            return localized("Transcripción cancelada", "Transcription cancelled")
        case .uploadFailed:
            return localized("Error al procesar el archivo", "Error while processing the file")
        case .invalidResponse:
            return localized("Respuesta inválida", "Invalid response")
        case .serverError(let message):
            return message
        case .downloadFailed(let message):
            return localized("Error de descarga: \(message)", "Download error: \(message)")
        case .coreMLNotSupported:
            return localized("Este modelo no soporta aceleración CoreML", "This model does not support CoreML acceleration")
        case .coreMLUnzipFailed:
            return localized("Error al descomprimir el acelerador Neural", "Failed to unzip Neural accelerator")
        }
    }
}

// MARK: - URLSessionDownloadDelegate

extension TranscriptionService: URLSessionDownloadDelegate {
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        print("DEBUG: Download finished to temp location: \(location.path)")
        
        // Copy to a safe location before the temp file is deleted
        let tempCopy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bin")
        do {
            try FileManager.default.copyItem(at: location, to: tempCopy)
            downloadContinuation?.resume(returning: tempCopy)
        } catch {
            downloadContinuation?.resume(throwing: TranscriptionError.downloadFailed(error.localizedDescription))
        }
        downloadContinuation = nil
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        
        // Throttle UI updates
        DispatchQueue.main.async { [weak self] in
            self?.downloadProgress?(p)
            self?.downloadBytesProgress?(totalBytesWritten, totalBytesExpectedToWrite)
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            print("DEBUG: Download failed with error: \(error.localizedDescription)")
            if (error as NSError).code == NSURLErrorCancelled {
                downloadContinuation?.resume(throwing: CancellationError())
            } else {
                downloadContinuation?.resume(throwing: TranscriptionError.downloadFailed(error.localizedDescription))
            }
            downloadContinuation = nil
            activeDownloadTask = nil
        }
    }
}
