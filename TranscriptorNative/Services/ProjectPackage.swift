import Foundation

/// Save/open a whole project (metadata + transcript + optional media) as a .transcriptor ZIP.
enum ProjectPackage {
    static let fileExtension = "transcriptor"
    private static let zip = URL(fileURLWithPath: "/usr/bin/zip")
    private static let unzip = URL(fileURLWithPath: "/usr/bin/unzip")

    static func save(transcription: Transcription, to destination: URL) async throws {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("txpkg_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let manifest: [String: Any] = [
            "version": 1,
            "title": transcription.title,
            "createdAt": ISO8601DateFormatter().string(from: transcription.createdAt),
            "language": transcription.language,
            "duration": transcription.duration
        ]
        try JSONSerialization.data(withJSONObject: manifest)
            .write(to: work.appendingPathComponent("manifest.json"))
        // Its original recording and the voices that the user knows are only in this Mac.
        var document = transcription
        document.recordingURL = nil
        document.suggestedNames = nil
        document.spokenNames = nil
        try JSONEncoder().encode(document)
            .write(to: work.appendingPathComponent("transcript.json"))

        if let media = transcription.sourceURL, FileManager.default.fileExists(atPath: media.path) {
            let mediaDir = work.appendingPathComponent("media")
            try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: media, to: mediaDir.appendingPathComponent(media.lastPathComponent))
        }

        let result = try await ProcessRunner.run(zip, ["-r", "-q", destination.path, "."], in: work)
        guard result.status == 0 else { throw ProjectError.zipFailed }
    }

    /// A project out of its package, in a temporary folder that `discard()` removes.
    struct Opened {
        let transcription: Transcription
        let media: URL?
        fileprivate let folder: URL

        func discard() { try? FileManager.default.removeItem(at: folder) }
    }

    static func open(from source: URL) async throws -> Opened {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("txpkg_open_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            return try await unpack(source, in: work)
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    private static func unpack(_ source: URL, in work: URL) async throws -> Opened {
        let result = try await ProcessRunner.run(unzip, ["-q", source.path, "-d", work.path])
        guard result.status == 0 else { throw ProjectError.unzipFailed }

        let data = try Data(contentsOf: work.appendingPathComponent("transcript.json"))
        let transcription = try JSONDecoder().decode(Transcription.self, from: data)
        let media = try? FileManager.default.contentsOfDirectory(
            at: work.appendingPathComponent("media"), includingPropertiesForKeys: nil, options: .skipsHiddenFiles).first
        return Opened(transcription: transcription, media: media, folder: work)
    }

    enum ProjectError: LocalizedError {
        case zipFailed, unzipFailed

        private var isSpanishUI: Bool {
            UserDefaults.standard.string(forKey: "app_ui_language") == "es"
        }

        private func localized(_ spanish: String, _ english: String) -> String {
            isSpanishUI ? spanish : english
        }

        var errorDescription: String? {
            switch self {
            case .zipFailed: return localized("No se pudo crear el paquete .transcriptor",
                                              "Could not create the .transcriptor package")
            case .unzipFailed: return localized("El paquete .transcriptor está dañado o es de otra app",
                                                "The .transcriptor package is damaged or from another app")
            }
        }
    }
}
