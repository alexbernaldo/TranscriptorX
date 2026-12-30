import CryptoKit
import Foundation

/// A model of Hugging Face, always the same version: another one could change its input or its output.
struct RemoteModel: Sendable {
    struct File: Sendable {
        let path: String
        let bytes: Int64
        /// Nil for a file too small to matter.
        let sha256: String?
    }

    enum DownloadError: LocalizedError {
        case refused(Int)
        case damaged(String)

        var errorDescription: String? {
            switch self {
            case .refused(let status): return TXL.f("error.model.download", "No se pudo descargar el modelo (HTTP %d)", status)
            case .damaged(let name): return TXL.f("error.model.damaged", "El modelo ha llegado dañado: %@", name)
            }
        }
    }

    /// «owner/name».
    let repository: String
    let revision: String
    let files: [File]

    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    /// Whether every file is there with its size.
    func isComplete(in folder: URL) -> Bool {
        files.allSatisfy { Self.size(of: folder.appendingPathComponent($0.path)) == $0.bytes }
    }

    /// Downloads the files that are missing and checks each one. After an error, the ones that arrived are kept.
    func download(to folder: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let total = Double(bytes)
        try await fetch(to: folder) { onProgress(Double($0) / total) }
    }

    /// The same, saying how many bytes there are.
    func fetch(
        to folder: URL, configuration: URLSessionConfiguration = .ephemeral, onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        var received: Int64 = 0
        for file in files {
            let destination = folder.appendingPathComponent(file.path)
            if Self.size(of: destination) != file.bytes {
                let before = received
                try await fetch(file, to: destination, configuration) { onProgress(before + $0) }
            }
            received += file.bytes
            onProgress(received)
        }
    }

    /// Until it is complete and checked, a file has another name.
    static func partial(_ file: URL) -> URL { file.appendingPathExtension("part") }

    /// How much of it is in the folder, counting the file that was cut.
    func received(in folder: URL) -> Int64 {
        files.reduce(0) { sum, file in
            let destination = folder.appendingPathComponent(file.path)
            if Self.size(of: destination) == file.bytes { return sum + file.bytes }
            return sum + min(Self.size(of: Self.partial(destination)) ?? 0, file.bytes)
        }
    }

    func address(of path: String) throws -> URL {
        guard let url = URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(path)") else { throw URLError(.badURL) }
        return url
    }

    private func fetch(
        _ file: File, to destination: URL, _ configuration: URLSessionConfiguration, onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let partial = Self.partial(destination)
        try await ResumableDownload.run(
            try address(of: file.path), range: 0..<file.bytes, to: partial, configuration: configuration, onProgress: onProgress)
        try Self.place(partial, at: destination, sha256: file.sha256)
    }

    /// Gives a file its name if it is the expected one. A damaged one is removed, to begin it again.
    static func place(_ file: URL, at destination: URL, sha256 expected: String?) throws {
        let manager = FileManager.default
        if let expected, try sha256(of: file) != expected {
            try manager.removeItem(at: file)
            throw DownloadError.damaged(destination.lastPathComponent)
        }
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.moveItem(at: file, to: destination)
    }

    private static func size(of file: URL) -> Int64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        return (attributes?[.size] as? NSNumber)?.int64Value
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 22), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
