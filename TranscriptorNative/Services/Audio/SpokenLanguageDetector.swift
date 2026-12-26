import Accelerate
import CoreML
import Foundation

/// Tells the language of a recording when nobody chose it.
/// Its model is downloaded the first time that a job has to detect the language, and then stays on the Mac.
actor SpokenLanguageDetector {
    static let shared = SpokenLanguageDetector()

    private static let archive = "VoxLingua107.mlpackage.zip"
    private static let remote = RemoteModel(
        repository: "ronyfadel/voxlingua107-coreml",
        revision: "45b2dc580e321f6cf2a4d97f87b3fa6321f23c27",
        files: [
            .init(path: "\(archive).part-aa", bytes: 8_388_608, sha256: "f6d01409f5047e38a62b3f873a4c423f062ef21416f0fec232025ff503c0eac1"),
            .init(path: "\(archive).part-ab", bytes: 8_388_608, sha256: "9d047a7bc37fda230c36481be12598639456c99b7ae2f47dcd689dbfb26a0d62"),
            .init(path: "\(archive).part-ac", bytes: 8_388_608, sha256: "ea7a8c85e4e35a8903d9677dfee3d6d3321ed89aec67aa8dba11b59d06441736"),
            .init(path: "\(archive).part-ad", bytes: 8_388_608, sha256: "7cf83e4c6e2b7a742d9f32e248e9e539d3f03711ab71210bffaab96b626f3c98"),
            .init(path: "\(archive).part-ae", bytes: 6_350_561, sha256: "ffb9b99cc0d6a56af654715f08228a49de24873eea9685272bb5840baee71fb9"),
        ])
    static var downloadSize: Int64 { remote.bytes }

    /// Pieces of the recording that are read, and how many of them are heard: the loudest ones.
    private static let pieces = 24
    private static let heardPieces = 12

    private var listener: SpokenLanguageListener?

    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Transcriptor/models/spoken-language/VoxLingua107.mlmodelc")
    }

    static var isDownloaded: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func delete() throws {
        try FileManager.default.removeItem(at: url)
        ModelStorageService.shared.notifyChanged()
    }

    /// The languages of a file, or nil when nothing in it sounds like one. `onDownload` is only called while the model arrives.
    func languages(in file: URL, onDownload: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> HeardLanguages? {
        let listener = try await loadedListener(onDownload: onDownload)
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        let audio = AudioLoader.canDecode(file)
            ? file : try await AudioPreprocessor.convert(file, to: .speech, name: "speech", in: workspace)
        let excerpts = try AudioLoader.excerpts(from: audio, seconds: SpokenLanguageListener.windowSeconds, count: Self.pieces)
        let windows = try Self.loudest(excerpts, count: Self.heardPieces).map {
            try Task.checkCancellation()
            return try listener.listen(to: $0[...])
        }
        return HeardLanguages(windows: windows)
    }

    /// Nobody speaks in the quiet ones.
    static func loudest(_ excerpts: [[Float]], count: Int) -> [[Float]] {
        excerpts.map { (samples: $0, energy: $0.isEmpty ? 0 : vDSP.meanSquare($0)) }
            .filter { $0.energy > 0 }
            .sorted { $0.energy > $1.energy }.prefix(count).map(\.samples)
    }

    private func loadedListener(onDownload: @escaping @Sendable (Double) -> Void) async throws -> SpokenLanguageListener {
        if let listener { return listener }
        if !Self.isDownloaded { try await download(onProgress: onDownload) }
        let listener = try SpokenLanguageListener(model: Self.url)
        self.listener = listener
        return listener
    }

    private func download(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        let folder = workspace.file("parts")
        try await Self.remote.download(to: folder, onProgress: onProgress)
        let archive = workspace.file(Self.archive)
        try Data().write(to: archive)
        let joined = try FileHandle(forWritingTo: archive)
        for part in Self.remote.files { try joined.write(contentsOf: Data(contentsOf: folder.appendingPathComponent(part.path))) }
        try joined.close()
        let result = try await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/ditto"), ["-xk", archive.path, workspace.file("model").path])
        guard result.status == 0 else { throw RemoteModel.DownloadError.damaged(Self.archive) }
        let compiled = try await MLModel.compileModel(at: workspace.file("model").appendingPathComponent("VoxLingua107.mlpackage"))
        try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Another job may have finished the same download meanwhile.
        if !Self.isDownloaded { try FileManager.default.moveItem(at: compiled, to: Self.url) }
        ModelStorageService.shared.notifyChanged()
        AppLogger.shared.log("Language detector ready", category: .model)
    }
}
