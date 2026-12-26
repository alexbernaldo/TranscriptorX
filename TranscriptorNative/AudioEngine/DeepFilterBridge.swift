import Foundation

/// Noise reduction with DeepFilterNet, a program included in the app.
enum DeepFilterBridge {
    /// Leaves some background, because removing all of it damages the voice.
    private static let maximumAttenuation = 42

    /// `file` must be a 48 kHz WAV.
    static func reduceNoise(of file: URL, in workspace: JobWorkspace) async throws -> URL {
        let output = workspace.file("denoised")
        let result = try await ProcessRunner.run(
            try AudioTool.locate("deep-filter"),
            [file.path, "-o", output.path, "--atten-lim-db", "\(maximumAttenuation)"], in: workspace.folder)
        return try AudioTool.output(output.appendingPathComponent(file.lastPathComponent), of: result)
    }
}

/// The programs in `AudioEngine/lib`.
enum AudioTool {
    static func locate(_ name: String) throws -> URL {
        var folders = [Bundle.main.resourceURL]
        #if DEBUG
        // The app in development uses the ones of the project.
        folders.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("lib"))
        #endif
        let tool = folders.compactMap { $0?.appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        guard let tool else { throw PreprocessorError.filterFailed("\(name) not found") }
        return tool
    }

    static func output(_ file: URL, of result: ProcessOutput) throws -> URL {
        guard result.status == 0, FileManager.default.fileExists(atPath: file.path) else {
            throw PreprocessorError.filterFailed(String(result.standardError.suffix(500)))
        }
        return file
    }
}
