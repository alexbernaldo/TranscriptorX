import CoreML
import FluidAudio
import Foundation

/// Finds where someone speaks, with the Silero model included in the app.
actor SpeechDetector {
    static let shared = SpeechDetector()

    private var manager: VadManager?

    /// Speech spans of 16 kHz mono samples.
    func speech(in samples: [Float]) async throws -> [TimeSpan] {
        let segments = try await loadedManager().segmentSpeech(samples)
        return SpeechCoverage.merged(segments.map { TimeSpan(start: $0.startTime, end: $0.endTime) })
    }

    /// Speech spans with the limits that the user chose.
    func speech(in samples: [Float], threshold: Double, minimumSilence: TimeInterval) async throws -> [TimeSpan] {
        var config = VadSegmentationConfig.default
        config.minSilenceDuration = minimumSilence
        config.negativeThreshold = max(0, Float(threshold) - config.negativeThresholdOffset)
        let segments = try await loadedManager().segmentSpeech(samples, config: config)
        return SpeechCoverage.merged(segments.map { TimeSpan(start: $0.startTime, end: $0.endTime) })
    }

    private func loadedManager() throws -> VadManager {
        if let manager { return manager }
        guard let url = Bundle.main.url(forResource: "silero-vad", withExtension: "mlmodelc") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = VadConfig.default.computeUnits
        let manager = VadManager(vadModel: try MLModel(contentsOf: url, configuration: configuration))
        self.manager = manager
        return manager
    }
}
