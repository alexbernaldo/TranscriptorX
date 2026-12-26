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
        var received: Int64 = 0
        for file in files {
            let destination = folder.appendingPathComponent(file.path)
            if Self.size(of: destination) != file.bytes {
                let before = received
                try await download(file, to: destination) { onProgress((Double(before) + $0 * Double(file.bytes)) / total) }
            }
            received += file.bytes
            onProgress(Double(received) / total)
        }
    }

    private func download(_ file: File, to destination: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let address = "https://huggingface.co/\(repository)/resolve/\(revision)/\(file.path)"
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        let (temporary, response) = try await URLSession.shared.download(from: url, delegate: DownloadProgress(onProgress))
        defer { try? FileManager.default.removeItem(at: temporary) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw DownloadError.refused(status) }
        if let expected = file.sha256, try Self.sha256(of: temporary) != expected { throw DownloadError.damaged(file.path) }
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.moveItem(at: temporary, to: destination)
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

/// Share of one download that has arrived.
private final class DownloadProgress: NSObject, URLSessionTaskDelegate {
    private let onProgress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(_ onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [onProgress] progress, _ in onProgress(progress.fractionCompleted) }
    }
}
