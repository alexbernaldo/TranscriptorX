import Foundation

/// Writes the changes of the editor: in order, off the main thread and only the newest version of each document.
/// Many changes in a row are one write.
final class DocumentSaver: @unchecked Sendable {
    static let shared = DocumentSaver { TranscriptionStorage.shared.saveQuietly($0) }

    private struct Change {
        let transcription: Transcription
        let completion: ((_ saved: Bool) -> Void)?
    }

    /// Longest time that a change waits to be written.
    private let delay: TimeInterval
    private let write: (Transcription) -> Bool
    private let queue = DispatchQueue(label: "transcriptor.document-saver", qos: .utility)
    private let lock = NSLock()
    private var waiting: [UUID: Change] = [:]
    private var order: [UUID] = []
    private var isScheduled = false

    init(delay: TimeInterval = 0.4, write: @escaping (Transcription) -> Bool) {
        self.delay = delay
        self.write = write
    }

    func schedule(_ transcription: Transcription, completion: ((_ saved: Bool) -> Void)? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if waiting.updateValue(Change(transcription: transcription, completion: completion), forKey: transcription.id) == nil {
            order.append(transcription.id)
        }
        guard !isScheduled else { return }
        isScheduled = true
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in _ = self?.writeWaiting() }
    }

    /// The newest version of a document that is not in the history yet.
    func pending(_ id: UUID) -> Transcription? {
        lock.lock()
        defer { lock.unlock() }
        return waiting[id]?.transcription
    }

    /// Writes what is waiting and returns when it is done, with the result of each document.
    /// One that fails keeps waiting for the next time.
    @discardableResult
    func flush() -> [UUID: Bool] {
        queue.sync { writeWaiting() }
    }

    /// The same without waiting for it.
    func flushSoon() {
        queue.async { [weak self] in _ = self?.writeWaiting() }
    }

    /// Forgets a document that is being deleted.
    func discard(_ id: UUID) {
        queue.sync {
            lock.lock()
            waiting[id] = nil
            order.removeAll { $0 == id }
            lock.unlock()
        }
    }

    /// Only on `queue`.
    private func writeWaiting() -> [UUID: Bool] {
        lock.lock()
        isScheduled = false
        let changes = order.compactMap { waiting[$0] }
        lock.unlock()

        var results: [UUID: Bool] = [:]
        for change in changes {
            let id = change.transcription.id
            let saved = write(change.transcription)
            results[id] = saved
            lock.lock()
            // It stays here while it is being written, unless a newer version has arrived.
            if saved, waiting[id]?.transcription == change.transcription {
                waiting[id] = nil
                order.removeAll { $0 == id }
            }
            lock.unlock()
            change.completion?(saved)
        }
        return results
    }
}
