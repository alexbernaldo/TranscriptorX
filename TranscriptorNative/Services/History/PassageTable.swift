import Foundation
import SQLite3

/// The passages of each document, to look for them without opening it. They are made again when its text changes.
extension TranscriptionDatabase {

    /// The documents whose passages are missing or old for this model («» when there is none), and the ones without a document are removed.
    func documentsToIndex(model: String) -> [UUID] {
        queue.sync {
            exec("""
                DELETE FROM passages WHERE document_id NOT IN (SELECT id FROM transcriptions);
                DELETE FROM passage_state WHERE document_id NOT IN (SELECT id FROM transcriptions);
                """)
            guard let stmt = prepare("""
                SELECT t.id FROM transcriptions t LEFT JOIN passage_state s ON s.document_id = t.id
                WHERE t.deleted_at IS NULL AND (s.fingerprint IS NULL OR s.model <> ? OR s.fingerprint <> \(Self.fingerprint("t"))) ORDER BY t.created_at DESC;
                """) else { return [] }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, 1, model)
            var ids: [UUID] = []
            while sqlite3_step(stmt) == SQLITE_ROW { if let id = string(at: stmt, 0).flatMap(UUID.init(uuidString:)) { ids.append(id) } }
            return ids
        }
    }

    /// What the passages take from the document besides its text: a change in that one removes the state when it is saved.
    private static func fingerprint(_ table: String) -> String {
        "(\(table).title || '|' || ifnull(json_extract(\(table).payload, '$.speakerNames'), ''))"
    }

    func save(_ passages: [Passage], of document: UUID, model: String) {
        queue.sync {
            exec("BEGIN IMMEDIATE; DELETE FROM passages WHERE document_id = '\(document.uuidString)';")
            for passage in passages {
                guard let stmt = prepare("INSERT INTO passages (document_id, time, text, vector) VALUES (?, ?, ?, ?);") else { continue }
                bind(stmt, 1, document.uuidString)
                bind(stmt, 2, passage.time)
                bind(stmt, 3, passage.text)
                if let vector = passage.vector { bind(stmt, 4, vector.withUnsafeBufferPointer { Data(buffer: $0) }) }
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
            if let stmt = prepare("""
                INSERT OR REPLACE INTO passage_state (document_id, model, fingerprint) SELECT id, ?, \(Self.fingerprint("transcriptions")) FROM transcriptions WHERE id = ?;
                """) {
                bind(stmt, 1, model)
                bind(stmt, 2, document.uuidString)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
            exec("COMMIT;")
        }
    }

    /// The ones of the history, without Recently Deleted.
    func passages() -> [Passage] {
        queue.sync {
            guard let stmt = prepare("""
                SELECT p.document_id, p.time, p.text, p.vector FROM passages p JOIN transcriptions t ON t.id = p.document_id
                WHERE t.deleted_at IS NULL ORDER BY t.created_at DESC, p.time;
                """) else { return [] }
            defer { sqlite3_finalize(stmt) }
            var passages: [Passage] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let document = string(at: stmt, 0).flatMap(UUID.init(uuidString:)) else { continue }
                let vector = sqlite3_column_blob(stmt, 3).map { bytes in
                    Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 3))).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                }
                passages.append(Passage(document: document, time: sqlite3_column_double(stmt, 1), text: string(at: stmt, 2) ?? "", vector: vector))
            }
            return passages
        }
    }
}
