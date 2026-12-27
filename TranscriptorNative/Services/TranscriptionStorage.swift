import Foundation

extension Notification.Name {
    static let transcriptionsDidChange = Notification.Name("transcriptionsDidChange")
}

// MARK: - Transcription Storage Service
/// API pública de persistencia del historial. Internamente delega en
/// `TranscriptionDatabase` (SQLite + FTS5, #6); el JSON monolítico solo
/// sobrevive como backup de migración (`transcriptions.json.bak`).
final class TranscriptionStorage {

    static let shared = TranscriptionStorage()

    private let fileManager = FileManager.default

    // Storage directory inside Application Support
    static var storageDirectory: URL {
        let fileManager = FileManager.default
        // The tests run inside the app: they must never open the history of the user.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil, !FullAppCheck.isOn { return testDirectory }
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appFolder = appSupport.appendingPathComponent("TranscriptorNative", isDirectory: true)

        // Create directory if needed
        if !fileManager.fileExists(atPath: appFolder.path) {
            try? fileManager.createDirectory(at: appFolder, withIntermediateDirectories: true)
        }

        return appFolder
    }

    private static let testDirectory: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("transcriptor_tests_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    var storageDirectory: URL { Self.storageDirectory }

    private var db: TranscriptionDatabase { TranscriptionDatabase.shared }

    private init() {}

    /// `ids` says which documents have changed; nil when it can be any.
    private func postDidChange(_ ids: [UUID]? = nil) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .transcriptionsDidChange, object: nil, userInfo: ids.map { [Self.changedIds: $0] })
        }
    }

    static let changedIds = "ids"

    // MARK: - Public API

    /// Rows of the active history, without the documents.
    func loadItems() -> [HistoryItem] { db.items() }

    /// Completes the rows of earlier versions; true when the list has to be read again.
    func completeOldRows() -> Bool { db.completeOldRows() }

    /// Applies a change to the latest version of one transcription.
    @discardableResult
    func update(id: UUID, _ change: (inout Transcription) -> Void) -> Transcription? {
        // Otherwise a change of the editor that is waiting would undo this one.
        DocumentSaver.shared.flush()
        guard let updated = db.update(id: id, change) else { return nil }
        postDidChange([id])
        return updated
    }

    /// Add or update a single transcription
    @discardableResult
    func saveTranscription(_ transcription: Transcription) -> Bool {
        let ok = db.upsert(transcription)
        postDidChange([transcription.id])
        return ok
    }

    /// Writes without posting `transcriptionsDidChange` (editor saves update the list themselves).
    @discardableResult
    func saveQuietly(_ transcription: Transcription) -> Bool {
        db.upsert(transcription)
    }

    func find(id: UUID) -> Transcription? { db.find(id: id) }

    var migrationOutcome: TranscriptionDatabase.MigrationOutcome { db.migrationOutcome }

    /// Soft-delete: pasa la transcripción a la papelera (#18).
    /// Papelera: el audio se elimina en purgeTrash/deleteForever (#18).
    func deleteTranscription(id: UUID) {
        // A change that is still waiting would bring it back.
        DocumentSaver.shared.flush()
        db.setDeleted(id: id, at: Date())
        postDidChange([id])
    }

    /// Toggle favorite status
    func toggleFavorite(id: UUID) -> Transcription? {
        update(id: id) { $0.isFavorite.toggle() }
    }

    // MARK: - Trash API (#18)

    /// Transcripciones en la papelera, ordenadas por fecha de borrado.
    func loadTrash() -> [(id: UUID, title: String, deletedAt: Date)] { db.trash() }

    /// Restaura una transcripción de la papelera al historial activo.
    func restoreTranscription(id: UUID) {
        db.setDeleted(id: id, at: nil)
        postDidChange([id])
    }

    /// Borrado definitivo: fila, audio guardado y grabación original.
    func deleteForever(id: UUID) {
        DocumentSaver.shared.discard(id)
        let recording = db.find(id: id)?.recordingURL
        db.removeForever(id: id)
        deleteAudioFile(for: id)
        if let recording { RecoveryManager.shared.deleteRecording(recording) }
        postDidChange([id])
    }

    /// Purga automática por retención (días en UserDefaults `trashRetentionDays`, default 30).
    func purgeTrash() {
        let days = UserDefaults.standard.object(forKey: "trashRetentionDays") as? Int ?? 30
        let purged = db.purgeTrash(olderThanDays: days)
        guard !purged.isEmpty else { return }
        for document in purged {
            deleteAudioFile(for: document.id)
            if let recording = document.recording { RecoveryManager.shared.deleteRecording(recording) }
        }
        AppLogger.shared.log("Purged \(purged.count) trashed transcriptions", category: .app)
        postDidChange(purged.map(\.id))
    }

    /// Búsqueda a nivel de texto sobre el historial activo (FTS5, con fallback LIKE).
    func searchTranscriptions(matching query: String) -> [TranscriptionDatabase.Found] {
        db.search(matching: query)
    }

    // MARK: - Audio File Management

    /// Copy audio file to app storage for persistence
    func persistAudioFile(from sourceURL: URL, for transcriptionId: UUID) -> URL? {
        let audioFolder = storageDirectory.appendingPathComponent("audio", isDirectory: true)

        // Create audio folder if needed
        if !fileManager.fileExists(atPath: audioFolder.path) {
            try? fileManager.createDirectory(at: audioFolder, withIntermediateDirectories: true)
        }

        let fileExtension = sourceURL.pathExtension
        let destinationURL = audioFolder.appendingPathComponent("\(transcriptionId.uuidString).\(fileExtension)")
        // A recording that was kept to transcribe it later is already there.
        guard destinationURL.standardizedFileURL != sourceURL.standardizedFileURL else { return destinationURL }

        do {
            // Remove existing file if any
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }

            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            AppLogger.shared.log("Persisted audio file to: \(destinationURL.lastPathComponent)", category: .app)
            return destinationURL
        } catch {
            AppLogger.shared.log("Failed to persist audio file: \(error.localizedDescription)", level: .error, category: .app)
            return nil
        }
    }

    /// Deletes the saved audio, whatever its format.
    func deleteAudioFile(for transcriptionId: UUID) {
        let folder = storageDirectory.appendingPathComponent("audio", isDirectory: true)
        let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(transcriptionId.uuidString + ".") {
            do {
                try fileManager.removeItem(at: file)
                AppLogger.shared.log("Deleted audio file: \(file.lastPathComponent)", category: .app)
            } catch {
                AppLogger.shared.logError(error, context: "Could not delete \(file.lastPathComponent)", category: .app)
            }
        }
    }
}
