import CoreML
import Foundation
import FluidAudio

/// «Quién habla»: who speaks and when, on this Mac. `TurnsModel` says it for up to eight people; when there are more, or without it,
/// FluidAudio's offline pipeline (pyannote community-1 segmentation, WeSpeaker embeddings, VBx clustering), whose model is also the
/// one that knows how a voice sounds.
///
/// The models (Hugging Face `FluidInference/speaker-diarization-coreml`, pinned
/// revision) are downloaded the first time a transcription asks for speakers and are
/// kept next to the whisper models. Nothing else leaves the Mac.
extension JobPhase {
    init(_ progress: SpeakerDiarizationService.Progress) {
        switch progress {
        case .downloadingModels(let fraction): self = .downloadingSpeakerModels(fraction: fraction)
        case .analysing(let fraction): self = .detectingSpeakers(fraction: fraction)
        }
    }
}

actor SpeakerDiarizationService {
    static let shared = SpeakerDiarizationService()

    enum Progress: Sendable {
        case downloadingModels(fraction: Double?)
        case analysing(fraction: Double?)
    }

    enum DiarizationError: LocalizedError {
        case modelsUnavailable(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .modelsUnavailable(let detail): return TXL.f("error.speakers.models", "Los modelos de hablantes no están disponibles: %@", detail)
            case .failed(let detail): return TXL.f("error.speakers.failed", "No se pudieron separar las voces: %@", detail)
            }
        }
    }

    private var models: OfflineDiarizerModels?

    /// One speaker at a time: every word goes to a single person (FluidAudio 0.18 overlaps turns by default).
    nonisolated static var configuration: OfflineDiarizerConfig {
        var config = OfflineDiarizerConfig.default
        config.postProcessing.exclusiveSegments = true
        // Neighbouring windows with the same speech share the voice: a fifth faster, and every word kept its speaker.
        config.embedding.skipStrategy = .maskSimilarity(threshold: 0.95)
        return config
    }

    /// `~/Library/Application Support/Transcriptor/diarization`.
    nonisolated static var modelsDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Transcriptor", isDirectory: true)
            .appendingPathComponent("diarization", isDirectory: true)
    }

    /// The compiled models are on disk (Settings shows «Descargado»).
    nonisolated static var areModelsDownloaded: Bool {
        let repo = modelsDirectory.appendingPathComponent(Repo.diarizer.folderName, isDirectory: true)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: repo.path)) ?? []
        return contents.contains { $0.hasSuffix(".mlmodelc") }
    }

    /// Speaker turns of 16 kHz mono samples.
    /// - Parameter count: how many people speak, when it is known
    func diarize(_ samples: [Float], speakers count: Int? = nil, progress: @escaping @Sendable (Progress) -> Void) async throws -> [SpeakerTurn] {
        if count == 1 { return [SpeakerTurn(start: 0, end: Double(samples.count) / Double(AudioLoader.speechSampleRate), label: "S1")] }
        if count ?? 0 <= TurnsModel.maximumPeople, let turns = try await turnsOfFew(samples, count: count, progress: progress) {
            let found = Set(turns.map(\.label)).count
            guard let count, found > 0, found < count else { return turns }
            // The user knows that there are more: the other model looks for exactly that many.
            do {
                let more = try await turnsOfMany(samples, count: count, isExact: true, progress: progress)
                return Set(more.map(\.label)).count > found ? more : turns
            } catch {
                try Task.checkCancellation()
                AppLogger.shared.logError(error, context: "Only \(found) speakers of \(count)", category: .transcription)
                return turns
            }
        }
        return try await turnsOfMany(samples, count: count, isExact: count ?? 0 > TurnsModel.maximumPeople, progress: progress)
    }

    // MARK: Up to eight people

    /// Nil when it cannot be used. With more people than it knows, unless `count` says so, it still makes fewer mistakes than the other one.
    private func turnsOfFew(
        _ samples: [Float], count: Int?, progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> [SpeakerTurn]? {
        do {
            if !TurnsModel.isDownloaded {
                progress(.downloadingModels(fraction: 0))
                try await TurnsModel.download { progress(.downloadingModels(fraction: $0)) }
            }
            try Task.checkCancellation()
            let diarizer = try await TurnsModel.load()
            progress(.analysing(fraction: 0))
            var probabilities: [Float] = []
            let block = 30 * AudioLoader.speechSampleRate
            for start in stride(from: 0, to: samples.count, by: block) {
                try Task.checkCancellation()
                diarizer.appendAudio(Array(samples[start..<min(start + block, samples.count)]))
                for chunk in try diarizer.processBufferedAudio() { probabilities += chunk.probabilities }
                progress(.analysing(fraction: Double(min(start + block, samples.count)) / Double(samples.count)))
            }
            for chunk in try diarizer.finishStream() { probabilities += chunk.probabilities }
            let turns = SpeakerTurns.turns(
                probabilities, speakers: TurnsModel.maximumPeople, frameSeconds: TurnsModel.frameSeconds, minimum: TurnsModel.minimumProbability, people: count)
            let people = Set(turns.map(\.label)).count
            AppLogger.shared.log("Speaker detection: \(people) people in \(turns.count) turns", category: .transcription)
            return turns
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            AppLogger.shared.logError(error, context: "Speakers with the other model", category: .transcription)
            return nil
        }
    }

    // MARK: More people

    private func turnsOfMany(
        _ samples: [Float], count: Int?, isExact: Bool, progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> [SpeakerTurn] {
        let manager = try await preparedManager(count: isExact ? count : nil, progress: progress)
        progress(.analysing(fraction: 0))
        let result: DiarizationResult
        do {
            result = try await manager.process(audio: samples) { done, total in
                progress(.analysing(fraction: total > 0 ? Double(done) / Double(total) : nil))
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DiarizationError.failed(error.localizedDescription)
        }
        if let timings = result.timings {
            AppLogger.shared.log(String(
                format: "Speaker detection: segmentation %.1f s, voices %.1f s, grouping %.1f s",
                timings.segmentationSeconds, timings.embeddingExtractionSeconds, timings.speakerClusteringSeconds), category: .transcription)
        }
        // To ask it for a number of people cuts the voices of a small group anywhere, so there the most alike are joined instead.
        let voices = SpeakerTurns.join(result.speakerDatabase ?? [:], until: count)
        return result.segments.map {
            SpeakerTurn(start: TimeInterval($0.startTimeSeconds),
                        end: TimeInterval($0.endTimeSeconds),
                        label: voices[$0.speakerId] ?? $0.speakerId)
        }
    }

    private func preparedManager(count: Int?, progress: @escaping @Sendable (Progress) -> Void) async throws -> OfflineDiarizerManager {
        let models: OfflineDiarizerModels
        if let loaded = self.models { models = loaded } else { models = try await Self.loadModels(progress: progress) }
        self.models = models
        let manager = OfflineDiarizerManager(config: count.map(Self.configuration.withSpeakers(exactly:)) ?? Self.configuration)
        manager.initialize(models: models)
        return manager
    }

    static func loadModels(progress: @escaping @Sendable (Progress) -> Void) async throws -> OfflineDiarizerModels {
        let directory = modelsDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !areModelsDownloaded { progress(.downloadingModels(fraction: 0)) }
        do {
            let load = {
                try await OfflineDiarizerModels.load(from: directory, configuration: nil) { update in
                    switch update.phase {
                    case .listing, .downloading:
                        progress(.downloadingModels(fraction: update.fractionCompleted))
                    case .compiling:
                        progress(.downloadingModels(fraction: nil))
                    }
                }
            }
            // La primera vez, «Quién habla» descarga el modelo de hablantes (lo avisa la ayuda de la
            // opción): es la única descarga ligada a una acción del usuario en un trabajo.
            return areModelsDownloaded ? try await load() : try await FluidNetworkGate.withUserDownload(load)
        } catch {
            throw DiarizationError.modelsUnavailable(error.localizedDescription)
        }
    }

    /// Frees the Core ML models (memory pressure or when the queue is idle).
    func unload() {
        models = nil
    }

    // MARK: Diagnostics

    /// Turned on with `defaults write <bundle id> diagnostics.speakerTurns -bool YES`.
    nonisolated static var diagnosticsEnabled: Bool {
        UserDefaults.standard.bool(forKey: "diagnostics.speakerTurns")
    }

    /// `~/Library/Application Support/Transcriptor/diagnostics`.
    nonisolated static var diagnosticsDirectory: URL {
        modelsDirectory.deletingLastPathComponent().appendingPathComponent("diagnostics", isDirectory: true)
    }

    /// Writes the raw turns, before they are assigned to the text, as
    /// `start<TAB>end<TAB>speaker` so the detector can be judged on its own.
    nonisolated static func exportDiagnostics(turns: [SpeakerTurn], source: URL) {
        guard diagnosticsEnabled else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(source.deletingPathExtension().lastPathComponent)-\(formatter.string(from: Date()))-turns.tsv"
        var tsv = "start\tend\tspeaker\n"
        for turn in turns {
            tsv += String(format: "%.3f\t%.3f\t%@\n", turn.start, turn.end, turn.label)
        }
        do {
            try FileManager.default.createDirectory(at: diagnosticsDirectory, withIntermediateDirectories: true)
            try tsv.write(to: diagnosticsDirectory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        } catch {
            AppLogger.shared.log("Could not write speaker diagnostics: \(error.localizedDescription)", level: .error, category: .transcription)
        }
    }
}
