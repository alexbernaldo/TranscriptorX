import CoreML
import Foundation

/// The HTDemucs model. It is downloaded the first time that a job isolates the voice, and then stays on the Mac.
actor VoiceIsolationModel {
    static let shared = VoiceIsolationModel()

    private static let name = "HTDemucs_CoreML"
    private static let remote = RemoteModel(
        repository: "dexxdean/htdemucs-coreml",
        revision: "8b4d48132d579d5aa53fb0569de605c64318a2af",
        files: [
            .init(path: "\(name).mlpackage/Manifest.json", bytes: 617, sha256: nil),
            .init(
                path: "\(name).mlpackage/Data/com.apple.CoreML/model.mlmodel", bytes: 42_821_996,
                sha256: "2df5b2241de48f4d9752403073488ab54d50ecb3a731acfa2e3e4ab3aac2f3c4"),
            .init(
                path: "\(name).mlpackage/Data/com.apple.CoreML/weights/weight.bin", bytes: 378_366_080,
                sha256: "3b7c1b77a48919f4fa8fe744bdf487f46d6c91e00cae09134c8287d4dfa92d6f"),
        ])
    static var downloadSize: Int64 { remote.bytes }

    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Transcriptor/voice-isolation/\(name).mlmodelc")
    }

    static var isDownloaded: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func delete() throws {
        try FileManager.default.removeItem(at: url)
        ModelStorageService.shared.notifyChanged()
    }

    /// Downloads the model if it is missing. `onProgress` is only called while it downloads.
    func prepare(onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard !Self.isDownloaded else { return Self.url }
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        let folder = workspace.file("download")
        try await Self.remote.download(to: folder, onProgress: onProgress)
        let compiled = try await MLModel.compileModel(at: folder.appendingPathComponent("\(Self.name).mlpackage"))
        try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Another job may have finished the same download meanwhile.
        if !Self.isDownloaded { try FileManager.default.moveItem(at: compiled, to: Self.url) }
        ModelStorageService.shared.notifyChanged()
        AppLogger.shared.log("Voice isolation model ready", category: .model)
        return Self.url
    }
}
