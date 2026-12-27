import Foundation
import SQLite3

/// Migraciones idempotentes del esquema de `transcriptions`.
/// v2 (modelos): `model_id` y `engine` (NULL = registro anterior → «Desconocido»).
/// v3 (lista): lo que muestra una fila del historial, para no abrir el documento. Una versión anterior de la app
/// deja estas columnas a NULL al guardar; `completeOldRows` las vuelve a rellenar.
/// v4 (voces): cómo suena cada persona a la que el usuario ha puesto nombre (`VoicePrint`).
/// v5 (preguntas): los trozos de cada documento, para buscar en todo el historial (`Passage`).
/// v6 (nombres): quién habla en cada documento, para decirlo en la lista y buscar a una persona.
enum TranscriptionSchema {
    static let currentVersion = 6

    private static let addedColumns = [
        ("model_id", "TEXT"), ("engine", "TEXT"),
        ("speaker_count", "INTEGER"), ("has_favorites", "INTEGER"), ("source_url", "TEXT"),
        ("speaker_names", "TEXT"),
    ]
    /// Holds everything that the list needs: the rows themselves, with the whole document inside, are not read.
    private static let listIndex = """
        DROP INDEX IF EXISTS idx_trans_list;
        CREATE INDEX IF NOT EXISTS idx_trans_list_names ON transcriptions(
            deleted_at, created_at DESC, id, title, duration, speaker_count, has_favorites, source_url, language, speaker_names);
        """

    /// Two models do not hear the same, so what one hears is never compared with what the other does.
    private static let voicePrints = """
        CREATE TABLE IF NOT EXISTS voice_prints (
            document_id TEXT NOT NULL, speaker INTEGER NOT NULL, name TEXT NOT NULL, seconds REAL NOT NULL,
            model TEXT NOT NULL, vector BLOB NOT NULL, created_at REAL NOT NULL, PRIMARY KEY (document_id, speaker));
        """

    private static let passages = """
        CREATE TABLE IF NOT EXISTS passages (document_id TEXT NOT NULL, time REAL NOT NULL, text TEXT NOT NULL, vector BLOB);
        CREATE INDEX IF NOT EXISTS idx_passages_document ON passages(document_id);
        CREATE TABLE IF NOT EXISTS passage_state (document_id TEXT PRIMARY KEY, model TEXT NOT NULL, fingerprint TEXT NOT NULL);
        """

    static func columns(of table: String, in db: OpaquePointer) -> Set<String> {
        var stmt: OpaquePointer?
        var names = Set<String>()
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK else { return names }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1) { names.insert(String(cString: c)) }
        }
        return names
    }

    static func userVersion(in db: OpaquePointer) -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
    }

    /// Seguro de llamar en cada arranque: solo añade lo que falta.
    @discardableResult
    static func migrate(_ db: OpaquePointer) -> Bool {
        let existing = columns(of: "transcriptions", in: db)
        guard !existing.isEmpty else { return false }   // la tabla aún no existe
        var ok = true
        for (column, type) in addedColumns where !existing.contains(column) {
            ok = sqlite3_exec(db, "ALTER TABLE transcriptions ADD COLUMN \(column) \(type);", nil, nil, nil) == SQLITE_OK && ok
        }
        ok = ok && sqlite3_exec(db, listIndex, nil, nil, nil) == SQLITE_OK && sqlite3_exec(db, voicePrints, nil, nil, nil) == SQLITE_OK
            && sqlite3_exec(db, passages, nil, nil, nil) == SQLITE_OK
        if ok, userVersion(in: db) < currentVersion {
            sqlite3_exec(db, "PRAGMA user_version = \(currentVersion);", nil, nil, nil)
        }
        return ok
    }

    /// Copies the whole database, page by page. `VACUUM INTO` would renumber the rows and break the search index.
    static func copy(_ db: OpaquePointer, to url: URL) -> Bool {
        let unfinished = url.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: unfinished)
        var target: OpaquePointer?
        guard sqlite3_open(unfinished.path, &target) == SQLITE_OK, let target else {
            sqlite3_close(target)
            return false
        }
        var result = SQLITE_ERROR
        if let backup = sqlite3_backup_init(target, "main", db, "main") {
            result = sqlite3_backup_step(backup, -1)
            sqlite3_backup_finish(backup)
        }
        // A voice that the user deletes must not stay in a copy.
        if result == SQLITE_DONE {
            // Out of WAL: a copy is one file.
            sqlite3_exec(target, "PRAGMA journal_mode = DELETE; PRAGMA secure_delete = ON;", nil, nil, nil)
            sqlite3_exec(target, "DELETE FROM voice_prints;", nil, nil, nil)
        }
        sqlite3_close(target)
        // macOS leaves them, empty, when a database is no longer in WAL.
        for name in ["-shm", "-wal"] { try? FileManager.default.removeItem(atPath: unfinished.path + name) }
        guard result == SQLITE_DONE else {
            try? FileManager.default.removeItem(at: unfinished)
            return false
        }
        return (try? FileManager.default.moveItem(at: unfinished, to: url)) != nil
    }
}
