import Foundation

struct ProcessOutput: Sendable {
    let status: Int32
    let standardOutput: Data
    let standardError: String

    var text: String { String(decoding: standardOutput, as: UTF8.self) }
}

/// Runs other programs without holding a thread while they work.
enum ProcessRunner {
    /// Apps opened from the Dock do not get the folders of Homebrew.
    static let searchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// Reads both outputs while the program runs, and stops it when the task is cancelled.
    /// `onOutput` receives the text of either output as it arrives.
    static func run(
        _ executable: URL, _ arguments: [String], in directory: URL? = nil,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessOutput {
        try Task.checkCancellation()
        let run = Run(executable, arguments, directory, onOutput)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { run.start($0) }
        } onCancel: {
            run.cancel()
        }
    }

    /// The first of the usual folders that has the program.
    static func find(_ name: String) -> URL? {
        searchPath.split(separator: ":").map { URL(fileURLWithPath: "\($0)/\(name)") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

private final class Run: @unchecked Sendable {
    /// A program that ignores the request to stop is killed after this time.
    private static let patience: TimeInterval = 2

    private let process = Process()
    private let output = Pipe()
    private let error = Pipe()
    private let onOutput: (@Sendable (String) -> Void)?
    private let pending = DispatchGroup()
    private let lock = NSLock()
    private var outputData = Data()
    private var errorData = Data()
    private var isCancelled = false
    private var continuation: CheckedContinuation<ProcessOutput, Error>?

    init(_ executable: URL, _ arguments: [String], _ directory: URL?, _ onOutput: (@Sendable (String) -> Void)?) {
        self.onOutput = onOutput
        process.executableURL = executable
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": ProcessRunner.searchPath]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = error
    }

    func start(_ continuation: CheckedContinuation<ProcessOutput, Error>) {
        lock.withLock { self.continuation = continuation }
        pending.enter()
        process.terminationHandler = { [self] _ in
            // A child of the program may keep the outputs open: a cancelled run does not wait for them.
            if lock.withLock({ isCancelled }) { finish(.failure(CancellationError())) }
            pending.leave()
        }
        do {
            try process.run()
        } catch {
            pending.leave()
            return finish(.failure(error))
        }
        drain(output) { self.outputData.append($0) }
        drain(error) { self.errorData.append($0) }
        if lock.withLock({ isCancelled }) { stop() }
        pending.notify(queue: .global(qos: .userInitiated)) { [self] in
            let result = lock.withLock {
                ProcessOutput(
                    status: process.terminationStatus, standardOutput: outputData,
                    standardError: String(decoding: errorData, as: UTF8.self))
            }
            finish(.success(result))
        }
    }

    func cancel() {
        let isRunning = lock.withLock {
            isCancelled = true
            return continuation != nil && process.isRunning
        }
        if isRunning { stop() }
    }

    private func stop() {
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.patience) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func drain(_ pipe: Pipe, _ store: @escaping (Data) -> Void) {
        pending.enter()
        pipe.fileHandleForReading.readabilityHandler = { [self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return pending.leave()
            }
            lock.withLock { store(data) }
            onOutput?(String(decoding: data, as: UTF8.self))
        }
    }

    private func finish(_ result: Result<ProcessOutput, Error>) {
        let continuation = lock.withLock {
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(with: result)
    }
}
