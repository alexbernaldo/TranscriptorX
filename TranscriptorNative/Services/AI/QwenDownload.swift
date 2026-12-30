import Foundation

/// The download of Qwen. What has arrived stays if it is paused, if the network is cut or if the app closes.
@MainActor
final class QwenDownload: ObservableObject {
    static let shared = QwenDownload(folder: QwenModel.directory)

    enum State: Equatable {
        case none
        case paused(Int64)
        case downloading(Int64)
        case failed(String)
        case ready
    }

    struct NoSpace: LocalizedError, Equatable {
        let needed: Int64
        let free: Int64
        var errorDescription: String? {
            TXL.f("ai.qwen.noSpace", "Hacen falta %@ libres y hay %@", TXFormat.bytes(needed), TXFormat.bytes(free))
        }
    }

    /// macOS needs some space to work.
    private static let spareSpace: Int64 = 2_000_000_000
    /// The bar does not need every piece of the network.
    private static let reportedStep: Int64 = 5_000_000

    @Published private(set) var state: State
    private let folder: URL
    private let freeSpace: (URL) -> Int64
    private var task: Task<Void, Never>?

    init(folder: URL, freeSpace: @escaping (URL) -> Int64 = QwenDownload.freeSpace(at:)) {
        (self.folder, self.freeSpace) = (folder, freeSpace)
        state = Self.stored(in: folder)
    }

    var isRunning: Bool { task != nil }

    private static func stored(in folder: URL) -> State {
        if QwenModel.isComplete(in: folder) { return .ready }
        let received = QwenModel.received(in: folder)
        return received > 0 ? .paused(received) : .none
    }

    /// `onReady` is called when everything is there.
    func start(onReady: @escaping @MainActor () -> Void = {}) {
        guard task == nil, state != .ready else { return }
        let received = QwenModel.received(in: folder)
        state = .downloading(received)
        task = Task {
            // A Mac that goes to sleep would stop it.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Model download")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                // The head is joined from its pieces, so for a moment it is twice.
                let needed = QwenModel.bytes - received + QwenModel.head.bytes + Self.spareSpace
                let free = freeSpace(folder)
                guard free >= needed else { throw NoSpace(needed: needed, free: free) }
                try await fetch()
                state = Self.stored(in: folder)
                if state == .ready {
                    AppLogger.shared.log("Qwen downloaded", category: .model)
                    onReady()
                }
            } catch is CancellationError {
                state = Self.stored(in: folder)
            } catch {
                AppLogger.shared.logError(error, context: "Qwen download", category: .model)
                state = .failed(error.localizedDescription)
            }
            task = nil
        }
    }

    private func fetch() async throws {
        let report = Report(step: Self.reportedStep) { [weak self] received in
            Task { @MainActor in
                guard let self, case .downloading = self.state else { return }
                self.state = .downloading(received)
            }
        }
        try await QwenModel.files.fetch(to: folder) { report.add($0) }
        try await QwenHead.fetch(to: folder) { report.add(QwenModel.files.bytes + $0) }
    }

    func pause() { task?.cancel() }

    /// Removes it, or what has arrived of it.
    func delete() async throws {
        task?.cancel()
        await task?.value
        for place in [folder, QwenModel.workFolder] where FileManager.default.fileExists(atPath: place.path) {
            try FileManager.default.removeItem(at: place)
        }
        state = .none
    }

    nonisolated static func freeSpace(at folder: URL) -> Int64 {
        // The folder may not exist yet.
        var place = folder
        while !FileManager.default.fileExists(atPath: place.path), place.path != "/" { place.deleteLastPathComponent() }
        let values = try? place.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

/// Says how much there is only when it has grown enough.
private final class Report: @unchecked Sendable {
    private let lock = NSLock()
    private let step: Int64
    private let onStep: @Sendable (Int64) -> Void
    private var last: Int64 = 0

    init(step: Int64, onStep: @escaping @Sendable (Int64) -> Void) { (self.step, self.onStep) = (step, onStep) }

    func add(_ received: Int64) {
        let isNew = lock.withLock {
            guard received >= last + step else { return false }
            last = received
            return true
        }
        if isNew { onStep(received) }
    }
}
