import AVFoundation
import Foundation

/// Runs the real transcription pipeline on one file and measures it. Nothing is saved to the history.
enum BenchRunner {
    enum BenchError: LocalizedError {
        case queueBusy
        case modelNotDownloaded(String)

        var errorDescription: String? {
            switch self {
            case .queueBusy: return TXL.t("bench.error.busy", "Espera a que la cola esté vacía para medir.")
            case .modelNotDownloaded(let id): return TXL.f("engine.error.notDownloaded", "%@ no está descargado.", ModelCatalog.formattedName(for: id))
            }
        }
    }

    static func run(file: URL, settings: TranscriptionSettings) async throws -> (report: BenchReport, text: String) {
        guard await !JobManager.shared.isProcessing else { throw BenchError.queueBusy }
        let settings = ModelSelection.prepare(settings, task: .files).settings
        guard TranscriptionService.shared.isModelDownloaded(settings.selectedModelId) else {
            throw BenchError.modelNotDownloaded(settings.selectedModelId)
        }
        let audioSeconds = try await AVURLAsset(url: file).load(.duration).seconds

        // Every run starts cold, so the load time is comparable.
        await ModelMemoryManager.shared.unloadAll()
        AppLogger.shared.log("Bench started: \(settings.selectedModelId)", category: .transcription)

        let clock = PhaseClock()
        let memory = MemoryMeter()
        await memory.start()
        let start = ProcessInfo.processInfo.systemUptime
        let result: TranscriptionResult
        do {
            result = try await TranscriptionService.shared.transcribe(
                file: file,
                modelId: settings.selectedModelId,
                settings: settings,
                onProgress: { _ in },
                onPhase: { clock.enter($0.measurementName) }
            )
        } catch {
            _ = await memory.stop()
            throw error
        }
        let wallSeconds = ProcessInfo.processInfo.systemUptime - start
        let peakMemory = await memory.stop()

        let report = BenchReport(
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            modelId: settings.selectedModelId,
            language: settings.language,
            audioSeconds: audioSeconds,
            wallSeconds: wallSeconds,
            phaseSeconds: clock.finish(),
            appPeakMemoryMB: peakMemory,
            toolPeakMemoryMB: MemoryMeter.largestToolMB(),
            segments: result.segments.count,
            words: BenchTextMetrics.words(in: result.plainText).count,
            fillers: BenchTextMetrics.fillerCount(in: result.plainText, language: settings.language),
            speakers: Set(result.segments.compactMap(\.speaker)).count,
            uncoveredSpeechSeconds: try await uncoveredSpeechSeconds(in: file, segments: result.segments)
        )
        AppLogger.shared.log("Bench finished in \(Int(wallSeconds)) s", category: .transcription)
        return (report, result.plainText)
    }

    /// Compares the text with the diarizer, which hears speech on its own.
    private static func uncoveredSpeechSeconds(in file: URL, segments: [TranscriptionSegment]) async throws -> Double? {
        guard SpeakerDiarizationService.areModelsDownloaded else { return nil }
        let turns = try await SpeakerDiarizationService.shared.diarize(AudioLoader.samples(from: file)) { _ in }
        return SpeechCoverage.uncovered(
            speech: turns.map { TimeSpan(start: $0.start, end: $0.end) },
            words: BenchTextMetrics.wordSpans(of: segments)
        ).reduce(0) { $0 + $1.duration }
    }
}
