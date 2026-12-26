import Foundation
import SQLite3

/// The voices, next to the history. They are never part of a document, so no export takes them.
extension TranscriptionDatabase {

    /// All the ones that a model has heard, the oldest first.
    func voicePrints(model: String) -> [VoicePrint] {
        queue.sync {
            guard let stmt = prepare("""
                SELECT document_id, speaker, name, seconds, vector FROM voice_prints WHERE model = ? ORDER BY created_at, speaker;
                """) else { return [] }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, 1, model)
            var prints: [VoicePrint] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let document = string(at: stmt, 0).flatMap(UUID.init(uuidString:)), let name = string(at: stmt, 2),
                      let bytes = sqlite3_column_blob(stmt, 4) else { continue }
                let vector = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 4)))
                    .withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                prints.append(VoicePrint(
                    document: document, speaker: Int(sqlite3_column_int64(stmt, 1)), name: name,
                    seconds: sqlite3_column_double(stmt, 3), vector: vector))
            }
            return prints
        }
    }

    func save(_ print: VoicePrint, model: String) {
        queue.sync {
            guard let stmt = prepare("""
                INSERT OR REPLACE INTO voice_prints (document_id, speaker, name, seconds, model, vector, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?);
                """) else { return }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, 1, print.document.uuidString)
            bind(stmt, 2, print.speaker)
            bind(stmt, 3, print.name)
            bind(stmt, 4, print.seconds)
            bind(stmt, 5, model)
            bind(stmt, 6, print.vector.withUnsafeBufferPointer { Data(buffer: $0) })
            bind(stmt, 7, Date().timeIntervalSince1970)
            if sqlite3_step(stmt) != SQLITE_DONE { AppLogger.shared.log("A voice could not be saved", level: .error, category: .app) }
        }
    }

    /// Removes them from the file too: SQLite would leave the bytes there until something else needs the room.
    func remove(_ prints: [VoicePrint]) {
        guard !prints.isEmpty else { return }
        queue.sync {
            exec("PRAGMA secure_delete = ON;")
            for print in prints {
                guard let stmt = prepare("DELETE FROM voice_prints WHERE document_id = ? AND speaker = ?;") else { continue }
                bind(stmt, 1, print.document.uuidString)
                bind(stmt, 2, print.speaker)
                if sqlite3_step(stmt) != SQLITE_DONE { AppLogger.shared.log("A voice could not be deleted", level: .error, category: .app) }
                sqlite3_finalize(stmt)
            }
            exec("PRAGMA secure_delete = OFF; PRAGMA wal_checkpoint(TRUNCATE);")
        }
    }
}
