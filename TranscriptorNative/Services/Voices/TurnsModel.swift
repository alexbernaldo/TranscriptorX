import FluidAudio
import Foundation

/// The model that says who speaks at each moment (NVIDIA Nemotron 3 Diarization), for a whole recording and while it is recorded.
/// It tells up to eight people apart, and gets the person wrong half as often as the one of before: `docs/models-eval-results.md`.
enum TurnsModel {
    static let maximumPeople = 8
    static let downloadSize: Int64 = 203_000_000
    static let frameSeconds = 0.01
    static let minimumProbability: Float = 0.5

    /// Answers three seconds late, as precise as the slower ones.
    static let config = Nemotron3Config.fast32

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FluidAudio/Models", isDirectory: true)
    }
    private static var repository: URL { folder.appendingPathComponent(Repo.nemotron3Diarization.folderName, isDirectory: true) }

    static var isDownloaded: Bool {
        FileManager.default.fileExists(atPath: repository.appendingPathComponent("\(config.hubSubdirectory)/\(config.modelFileName)/coremldata.bin").path)
    }

    static func delete() throws {
        try FileManager.default.removeItem(at: repository)
        ModelStorageService.shared.notifyChanged()
    }

    static func download(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await FluidNetworkGate.withUserDownload {
            try await Nemotron3Models.loadFromHuggingFace(config: config, cacheDirectory: folder) { onProgress($0.fractionCompleted) }
        }
        ModelStorageService.shared.notifyChanged()
    }

    /// The one that is on the Mac.
    static func load() async throws -> Nemotron3Diarizer { try await load(tracks: 1)[0] }

    /// One for each track, with the model only once in memory.
    static func load(tracks: Int) async throws -> [Nemotron3Diarizer] {
        let models = try await Nemotron3Models.loadFromHuggingFace(config: config, cacheDirectory: folder)
        return (0..<tracks).map { _ in Nemotron3Diarizer(config: config, models: models) }
    }
}
