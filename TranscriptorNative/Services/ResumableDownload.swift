import Foundation

/// Downloads a file, or a part of it, and goes on from where it stopped.
final class ResumableDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// A cut in the network does not end a download of several gigabytes. Each piece that arrives starts the count again.
    private static let attempts = 5
    private static let pause: Duration = .seconds(2)

    private let url: URL
    private let range: Range<Int64>
    private let file: URL
    private let onProgress: @Sendable (Int64) -> Void

    private let lock = NSLock()
    private var handle: FileHandle?
    private var received: Int64 = 0
    private var failure: Error?
    private var continuation: CheckedContinuation<Void, Error>?
    /// It can end before anyone waits for it, when it is cancelled at the start.
    private var result: Result<Void, Error>?

    private init(_ url: URL, _ range: Range<Int64>, _ file: URL, _ onProgress: @escaping @Sendable (Int64) -> Void) {
        (self.url, self.range, self.file, self.onProgress) = (url, range, file, onProgress)
    }

    /// Writes in `file` the bytes of `range`. What the file already has is not asked for again. `onProgress` receives how many there are.
    static func run(
        _ url: URL, range: Range<Int64>, to file: URL, configuration: URLSessionConfiguration = .ephemeral,
        onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if size(of: file) > Int64(range.count) { try FileManager.default.removeItem(at: file) }
        var failures = 0
        while true {
            let before = size(of: file)
            onProgress(before)
            if before == Int64(range.count) { return }
            do {
                try await ResumableDownload(url, range, file, onProgress).start(configuration)
            } catch let error as URLError where error.code != .cancelled {
                try Task.checkCancellation()
                failures = size(of: file) > before ? 1 : failures + 1
                guard failures < attempts else { throw error }
                try await Task.sleep(for: pause)
            }
        }
    }

    static func size(of file: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func start(_ configuration: URLSessionConfiguration) async throws {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        received = Int64(try handle.seekToEnd())
        self.handle = handle
        var request = URLRequest(url: url)
        request.setValue("bytes=\(range.lowerBound + received)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let result = lock.withLock {
                        self.continuation = continuation
                        return self.result
                    }
                    if let result { continuation.resume(with: result) } else { task.resume() }
                }
            } onCancel: {
                task.cancel()
            }
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // A server that sends the whole file is only right when it was asked for from its start.
        let isRight = status == 206 || (status == 200 && range.lowerBound + received == 0)
        if !isRight { failure = RemoteModel.DownloadError.refused(status) }
        completionHandler(isRight ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            // Never more than what was asked for.
            let wanted = data.prefix(Int(clamping: Int64(range.count) - received))
            try handle?.write(contentsOf: wanted)
            received += Int64(wanted.count)
            onProgress(received)
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Result<Void, Error> = (failure ?? error).map { .failure($0) } ?? .success(())
        let continuation = lock.withLock {
            self.result = result
            return self.continuation
        }
        continuation?.resume(with: result)
    }
}
