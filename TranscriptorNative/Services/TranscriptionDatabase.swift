import Foundation
import SQLite3

// MARK: - Transcription Database (SQLite + FTS5)
/// Backend de persistencia para el historial de transcripciones (#6).
///
/// Tabla única con payload JSON completo (evita drift de espejo cuando el modelo
/// evoluciona) + espejo FTS5 contentless para búsqueda a nivel de texto. La lista del
/// historial lee solo columnas, sin decodificar documentos.
/// Conexión con WAL, FULLMUTEX y busy_timeout; acceso serial vía `queue`.
final class TranscriptionDatabase {

    static let shared = TranscriptionDatabase(storageDirectory: TranscriptionStorage.storageDirectory)

    /// Result of the one-shot `transcriptions.json` → SQLite migration in this launch (spec 8.6).
    enum MigrationOutcome: Equatable {
        case none
        case migrated(backup: URL)
        case failed(String)
    }
    private(set) var migrationOutcome: MigrationOutcome = .none
    /// The legacy file is present and still needs migrating (checked without opening the database).
    static var needsLegacyMigration: Bool {
        FileManager.default.fileExists(
            atPath: TranscriptionStorage.storageDirectory.appendingPathComponent("transcriptions.json").path)
    }

    private var db: OpaquePointer?
    let queue = DispatchQueue(label: "transcriptor.sqlite")   // acceso serial
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    private let storageDirectory: URL

    private var dbURL: URL {
        storageDirectory.appendingPathComponent("transcriptions.sqlite")
    }

    init(storageDirectory: URL) {
        self.storageDirectory = storageDirectory
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        openAndMigrate()
    }

    // MARK: - Connection

    private func openAndMigrate() {
        let url = dbURL
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                              nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            AppLogger.shared.log("SQLite open failed: \(message)", level: .error, category: .app)
            return
        }
        db = handle
        exec("PRAGMA journal_mode=WAL;")
        exec("PRAGMA busy_timeout=3000;")
        exec("""
        CREATE TABLE IF NOT EXISTS transcriptions (
            id TEXT PRIMARY KEY, payload TEXT NOT NULL, title TEXT NOT NULL,
            created_at REAL NOT NULL, duration REAL NOT NULL,
            is_favorite INTEGER NOT NULL, language TEXT NOT NULL, deleted_at REAL);
        CREATE INDEX IF NOT EXISTS idx_trans_created ON transcriptions(created_at DESC);
        CREATE INDEX IF NOT EXISTS idx_trans_deleted ON transcriptions(deleted_at);
        CREATE VIRTUAL TABLE IF NOT EXISTS transcriptions_fts USING fts5(title, text, content='');
        """)
        let version = TranscriptionSchema.userVersion(in: handle)
        if version < TranscriptionSchema.currentVersion, countRows() > 0 { keepCopy(of: handle, version: version) }
        TranscriptionSchema.migrate(handle)
        importLegacyJSONIfNeeded()
    }

    /// Leaves the history as it was before changing its format, once per version.
    private func keepCopy(of handle: OpaquePointer, version: Int) {
        let copy = storageDirectory.appendingPathComponent("transcriptions-v\(version).backup.sqlite")
        guard !FileManager.default.fileExists(atPath: copy.path) else { return }
        let isCopied = TranscriptionSchema.copy(handle, to: copy)
        // The change only adds columns, so it goes on without the copy.
        AppLogger.shared.log(
            isCopied ? "History copied to \(copy.lastPathComponent)" : "Could not copy the history before updating it",
            level: isCopied ? .info : .error, category: .app)
    }

    /// Ejecuta SQL sin resultados (PRAGMA, DDL, multi-statement).
    func exec(_ sql: String) {
        guard let db else { return }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? "unknown"
            AppLogger.shared.log("SQLite exec error: \(message)", level: .error, category: .app)
            sqlite3_free(errMsg)
        }
    }

    /// Prepara una sentencia dentro de `queue.sync`.
    func prepare(_ sql: String) -> OpaquePointer? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            AppLogger.shared.log("SQLite prepare error: \(String(cString: sqlite3_errmsg(db)))",
                                 level: .error, category: .app)
            return nil
        }
        return stmt
    }

    // MARK: - Bind helpers

    func bind(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, (value as NSString).utf8String, -1, SQLITE_TRANSIENT)
    }

    func bind(_ stmt: OpaquePointer?, _ index: Int32, _ value: Double) {
        sqlite3_bind_double(stmt, index, value)
    }

    func bind(_ stmt: OpaquePointer?, _ index: Int32, _ value: Data) {
        _ = value.withUnsafeBytes { sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32($0.count), SQLITE_TRANSIENT) }
    }

    func bind(_ stmt: OpaquePointer?, _ index: Int32, _ value: Int) {
        sqlite3_bind_int64(stmt, index, Int64(value))
    }

    private func bindNull(_ stmt: OpaquePointer?, _ index: Int32) {
        sqlite3_bind_null(stmt, index)
    }

    /// SQLITE_TRANSIENT: SQLite copia el texto (Swift puede liberarlo tras el bind).
    private var SQLITE_TRANSIENT: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }

    // MARK: - CRUD

    /// Inserta o reemplaza una transcripción y sincroniza el espejo FTS.
    @discardableResult
    func upsert(_ t: Transcription, isDeleted: Bool = false) -> Bool {
        queue.sync { write(t, deletedAt: isDeleted ? Date().timeIntervalSince1970 : nil) }
    }

    /// Reads, changes and writes one transcription in a single step, so no other save is lost in between.
    func update(id: UUID, _ change: (inout Transcription) -> Void) -> Transcription? {
        queue.sync {
            guard var stored = storedRow(id: id) else { return nil }
            change(&stored.transcription)
            return write(stored.transcription, deletedAt: stored.deletedAt) ? stored.transcription : nil
        }
    }

    private func storedRow(id: UUID) -> (transcription: Transcription, deletedAt: Double?)? {
        guard let stmt = prepare("SELECT payload, deleted_at FROM transcriptions WHERE id = ?;") else { return nil }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW, let transcription = decodePayload(at: stmt, column: 0) else { return nil }
        let isActive = sqlite3_column_type(stmt, 1) == SQLITE_NULL
        return (transcription, isActive ? nil : sqlite3_column_double(stmt, 1))
    }

    /// Escribe la fila y su espejo FTS en una transacción. Solo dentro de `queue`.
    private func write(_ t: Transcription, deletedAt: Double?) -> Bool {
        guard let payload = try? String(data: encoder.encode(t), encoding: .utf8) else {
            AppLogger.shared.log("SQLite upsert: encode failed for \(t.id)", level: .error, category: .app)
            return false
        }
        exec("BEGIN IMMEDIATE;")
        let old = indexedEntry(of: t.id)
        guard let db, writeRow(t, payload: payload, deletedAt: deletedAt) else {
            exec("ROLLBACK;")
            return false
        }
        // The search index only changes with the text. If it fails, the document is still worth keeping.
        if old == nil || old?.title != t.title || old?.text != t.text {
            if let old { ftsDelete(rowid: old.row, title: old.title, text: old.text) }
            ftsInsert(rowid: old?.row ?? sqlite3_last_insert_rowid(db), title: t.title, text: t.text)
            exec("DELETE FROM passage_state WHERE document_id = '\(t.id.uuidString)';")
        }
        guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
            AppLogger.shared.log("SQLite commit error: \(String(cString: sqlite3_errmsg(db)))", level: .error, category: .app)
            exec("ROLLBACK;")
            return false
        }
        return true
    }

    private func writeRow(_ t: Transcription, payload: String, deletedAt: Double?) -> Bool {
        guard let db, let stmt = prepare("""
            INSERT INTO transcriptions
                (id, payload, title, created_at, duration, is_favorite, language, deleted_at, model_id, engine,
                 speaker_count, has_favorites, source_url, speaker_names)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                payload = excluded.payload, title = excluded.title, created_at = excluded.created_at,
                duration = excluded.duration, is_favorite = excluded.is_favorite, language = excluded.language,
                deleted_at = excluded.deleted_at, model_id = excluded.model_id, engine = excluded.engine,
                speaker_count = excluded.speaker_count, has_favorites = excluded.has_favorites,
                source_url = excluded.source_url, speaker_names = excluded.speaker_names;
        """) else { return false }
        defer { sqlite3_finalize(stmt) }
        let item = HistoryItem(t)
        bind(stmt, 1, t.id.uuidString)
        bind(stmt, 2, payload)
        bind(stmt, 3, t.title)
        bind(stmt, 4, t.createdAt.timeIntervalSince1970)
        bind(stmt, 5, t.duration)
        bind(stmt, 6, t.isFavorite ? 1 : 0)
        bind(stmt, 7, t.language)
        if let deletedAt { bind(stmt, 8, deletedAt) } else { bindNull(stmt, 8) }
        if let modelId = t.modelId { bind(stmt, 9, modelId) } else { bindNull(stmt, 9) }
        if let engine = t.engine { bind(stmt, 10, engine) } else { bindNull(stmt, 10) }
        bind(stmt, 11, item.speakerCount)
        bind(stmt, 12, item.hasFavorites ? 1 : 0)
        if let source = t.sourceURL { bind(stmt, 13, source.absoluteString) } else { bindNull(stmt, 13) }
        bind(stmt, 14, item.speakerNames.joined(separator: Self.nameSeparator))
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            AppLogger.shared.log("SQLite upsert error: \(String(cString: sqlite3_errmsg(db)))", level: .error, category: .app)
            return false
        }
        return true
    }

    /// What the search index has of a document, without decoding it.
    private func indexedEntry(of id: UUID) -> (row: Int64, title: String, text: String)? {
        guard let stmt = prepare("SELECT rowid, title, json_extract(payload, '$.text') FROM transcriptions WHERE id = ?;") else { return nil }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return (sqlite3_column_int64(stmt, 0), string(at: stmt, 1) ?? "", string(at: stmt, 2) ?? "")
    }

    func string(at stmt: OpaquePointer?, _ column: Int32) -> String? {
        sqlite3_column_text(stmt, column).map { String(cString: $0) }
    }

    // MARK: - FTS5 contentless deletes
    // Con `content=''` el DELETE FROM directo falla ("cannot DELETE from contentless
    // fts5 table"); hay que usar el comando especial 'delete' con los valores originales.

    private func ftsDelete(rowid: Int64, title: String, text: String) {
        guard let db,
              let stmt = prepare("""
                  INSERT INTO transcriptions_fts(transcriptions_fts, rowid, title, text)
                  VALUES('delete', ?, ?, ?);
              """) else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, rowid)
        bind(stmt, 2, title)
        bind(stmt, 3, text)
        if sqlite3_step(stmt) != SQLITE_DONE {
            AppLogger.shared.log("SQLite FTS delete error: \(String(cString: sqlite3_errmsg(db)))",
                                 level: .error, category: .app)
        }
    }

    private func ftsInsert(rowid: Int64, title: String, text: String) {
        guard let db, let stmt = prepare("INSERT INTO transcriptions_fts(rowid, title, text) VALUES (?, ?, ?);") else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, rowid)
        bind(stmt, 2, title)
        bind(stmt, 3, text)
        if sqlite3_step(stmt) != SQLITE_DONE {
            AppLogger.shared.log("SQLite FTS sync error: \(String(cString: sqlite3_errmsg(db)))", level: .error, category: .app)
        }
    }

    /// Quita del espejo FTS la entrada de `id`.
    private func ftsDeleteEntry(of id: UUID) {
        guard let entry = indexedEntry(of: id) else { return }
        ftsDelete(rowid: entry.row, title: entry.title, text: entry.text)
    }

    // MARK: - List

    private static let itemColumns = "id, title, created_at, duration, speaker_count, has_favorites, source_url, language, speaker_names"
    /// Nobody writes a line break in a name.
    private static let nameSeparator = "\n"
    /// Marks a row whose document cannot be read, so it is left out of the list.
    private static let unreadable = -1

    /// Filas del historial (sin papelera), de la más reciente a la más antigua.
    func items() -> [HistoryItem] {
        queue.sync {
            guard let stmt = prepare("""
                SELECT \(Self.itemColumns) FROM transcriptions
                WHERE deleted_at IS NULL AND ifnull(speaker_count, 0) <> \(Self.unreadable) ORDER BY created_at DESC;
                """) else { return [] }
            defer { sqlite3_finalize(stmt) }
            var items: [HistoryItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let item = item(at: stmt) { items.append(item) }
            }
            return items
        }
    }

    private func item(at stmt: OpaquePointer?) -> HistoryItem? {
        guard let id = string(at: stmt, 0).flatMap(UUID.init(uuidString:)) else { return nil }
        return HistoryItem(
            id: id, title: string(at: stmt, 1) ?? "", createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)),
            duration: sqlite3_column_double(stmt, 3), speakerCount: Int(sqlite3_column_int(stmt, 4)),
            hasFavorites: sqlite3_column_int(stmt, 5) != 0, sourceURL: string(at: stmt, 6).flatMap(URL.init(string:)),
            language: string(at: stmt, 7) ?? "",
            speakerNames: (string(at: stmt, 8) ?? "").components(separatedBy: Self.nameSeparator).filter { !$0.isEmpty })
    }

    /// Papelera, de la borrada más tarde a la más antigua (días restantes, spec 6.14).
    func trash() -> [(id: UUID, title: String, deletedAt: Date)] {
        queue.sync {
            guard let stmt = prepare("""
                SELECT id, title, deleted_at FROM transcriptions
                WHERE deleted_at IS NOT NULL AND ifnull(speaker_count, 0) <> \(Self.unreadable) ORDER BY deleted_at DESC;
                """) else { return [] }
            defer { sqlite3_finalize(stmt) }
            var rows: [(UUID, String, Date)] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = string(at: stmt, 0).flatMap(UUID.init(uuidString:)) else { continue }
                rows.append((id, string(at: stmt, 1) ?? "", Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))))
            }
            return rows
        }
    }

    /// Fills the columns of the list in rows saved by earlier versions, a few at a time.
    /// Returns whether there was any.
    func completeOldRows() -> Bool {
        let batch = 10
        var isChanged = false
        while true {
            let completed: Int = queue.sync {
                guard let stmt = prepare("SELECT id, payload FROM transcriptions WHERE speaker_count IS NULL OR speaker_names IS NULL LIMIT \(batch);") else { return 0 }
                var rows: [(id: String, transcription: Transcription?)] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    rows.append((string(at: stmt, 0) ?? "", decodePayload(at: stmt, column: 1)))
                }
                sqlite3_finalize(stmt)
                exec("BEGIN IMMEDIATE;")
                let written = rows.filter { completeRow($0.id, with: $0.transcription) }.count
                exec("COMMIT;")
                return written
            }
            guard completed > 0 else { return isChanged }
            isChanged = true
        }
    }

    private func completeRow(_ id: String, with transcription: Transcription?) -> Bool {
        guard let stmt = prepare("UPDATE transcriptions SET speaker_count = ?, has_favorites = ?, source_url = ?, speaker_names = ? WHERE id = ?;") else { return false }
        defer { sqlite3_finalize(stmt) }
        let item = transcription.map(HistoryItem.init)
        bind(stmt, 1, item?.speakerCount ?? Self.unreadable)
        bind(stmt, 2, item?.hasFavorites == true ? 1 : 0)
        if let source = transcription?.sourceURL { bind(stmt, 3, source.absoluteString) } else { bindNull(stmt, 3) }
        bind(stmt, 4, (item?.speakerNames ?? []).joined(separator: Self.nameSeparator))
        bind(stmt, 5, id)
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    /// Busca una transcripción por id.
    func find(id: UUID) -> Transcription? {
        queue.sync {
            guard let stmt = prepare("SELECT payload FROM transcriptions WHERE id = ?;") else { return nil }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, 1, id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return decodePayload(at: stmt, column: 0)
        }
    }

    /// Soft-delete / restaura (`date == nil` → activo).
    func setDeleted(id: UUID, at date: Date?) {
        queue.sync {
            guard let db else { return }
            guard let stmt = prepare("UPDATE transcriptions SET deleted_at = ? WHERE id = ?;") else { return }
            defer { sqlite3_finalize(stmt) }
            if let date {
                bind(stmt, 1, date.timeIntervalSince1970)
            } else {
                bindNull(stmt, 1)
            }
            bind(stmt, 2, id.uuidString)
            if sqlite3_step(stmt) != SQLITE_DONE {
                AppLogger.shared.log("SQLite setDeleted error: \(String(cString: sqlite3_errmsg(db)))",
                                     level: .error, category: .app)
            }
        }
    }

    /// Borrado definitivo (fila + espejo FTS).
    func removeForever(id: UUID) {
        queue.sync {
            ftsDeleteEntry(of: id)
            guard let stmt = prepare("DELETE FROM transcriptions WHERE id = ?;") else { return }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
            exec("DELETE FROM passages WHERE document_id = '\(id.uuidString)'; DELETE FROM passage_state WHERE document_id = '\(id.uuidString)';")
        }
    }

    struct Found {
        let item: HistoryItem
        let text: String
    }

    /// Búsqueda FTS5 (frase literal escapada). Si MATCH falla por input
    /// degenerado → fallback sobre título + texto en memoria.
    func search(matching query: String) -> [Found] {
        queue.sync { ftsSearch(matchPhrase: ftsPhrase(query)) ?? plainSearch(query) }
    }

    private static let foundColumns = itemColumns + ", json_extract(payload, '$.text')"

    private func ftsSearch(matchPhrase phrase: String) -> [Found]? {
        guard let stmt = prepare("""
            SELECT \(Self.foundColumns) FROM transcriptions
            WHERE rowid IN (SELECT rowid FROM transcriptions_fts WHERE transcriptions_fts MATCH ?) AND deleted_at IS NULL
            ORDER BY created_at DESC;
        """) else { return nil }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, phrase)
        guard let rows = foundRows(stmt) else {
            // Input degenerado para FTS → fallback
            AppLogger.shared.log("SQLite FTS MATCH failed, reading every text", level: .warning, category: .app)
            return nil
        }
        return rows
    }

    private func plainSearch(_ query: String) -> [Found] {
        guard let stmt = prepare("SELECT \(Self.foundColumns) FROM transcriptions WHERE deleted_at IS NULL;") else { return [] }
        defer { sqlite3_finalize(stmt) }
        let needle = query.lowercased()
        return (foundRows(stmt) ?? []).filter {
            $0.item.title.lowercased().contains(needle) || $0.text.lowercased().contains(needle)
        }
    }

    /// nil when the query cannot be run; the ones read so far when the search is cancelled.
    private func foundRows(_ stmt: OpaquePointer?) -> [Found]? {
        var rows: [Found] = []
        while !Task.isCancelled {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                if let item = item(at: stmt) { rows.append(Found(item: item, text: string(at: stmt, 9) ?? "")) }
            case SQLITE_DONE:
                return rows
            default:
                return nil
            }
        }
        return rows
    }

    /// Escapa una consulta como frase FTS5 literal (comillas duplicadas). La última palabra puede estar a medias.
    private func ftsPhrase(_ query: String) -> String {
        "\"" + query.replacingOccurrences(of: "\"", with: "\"\"") + "\"*"
    }

    /// Elimina de la papelera los registros con más de `days` días.
    /// Devuelve los purgados, para que el llamador limpie su audio y su grabación.
    func purgeTrash(olderThanDays days: Int) -> [(id: UUID, recording: URL?)] {
        queue.sync {
            guard days > 0 else { return [] }
            let cutoff = Date().addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970
            guard let stmt = prepare(
                "SELECT id, json_extract(payload, '$.recordingURL') FROM transcriptions WHERE deleted_at IS NOT NULL AND deleted_at < ?;"
            ) else { return [] }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, 1, cutoff)
            var purged: [(id: UUID, recording: URL?)] = []
            while sqlite3_step(stmt) == SQLITE_ROW,
                  let cString = sqlite3_column_text(stmt, 0),
                  let id = UUID(uuidString: String(cString: cString)) {
                purged.append((id, string(at: stmt, 1).flatMap(URL.init(string:))))
            }
            for (id, _) in purged {
                ftsDeleteEntry(of: id)
                guard let del = prepare("DELETE FROM transcriptions WHERE id = ?;") else { continue }
                bind(del, 1, id.uuidString)
                sqlite3_step(del)
                sqlite3_finalize(del)
            }
            return purged
        }
    }

    // MARK: - Row decoding

    private func decodePayload(at stmt: OpaquePointer?, column: Int32) -> Transcription? {
        guard let cString = sqlite3_column_text(stmt, column) else { return nil }
        let payload = String(cString: cString)
        guard let data = payload.data(using: .utf8),
              let t = try? decoder.decode(Transcription.self, from: data) else {
            AppLogger.shared.log("SQLite: skipped undecodable row", level: .error, category: .app)
            return nil
        }
        return t
    }

    private func countRows() -> Int {
        guard let stmt = prepare("SELECT COUNT(*) FROM transcriptions;") else { return 0 }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    // MARK: - Legacy JSON migration (one-shot)

    /// Migra `transcriptions.json` → SQLite. El JSON nunca se borra: se renombora
    /// a `.bak` (red de seguridad).
    private func importLegacyJSONIfNeeded() {
        let json = storageDirectory.appendingPathComponent("transcriptions.json")
        guard FileManager.default.fileExists(atPath: json.path) else { return }

        // ¿Ya migrado? Si la tabla tiene filas, el JSON es redundante → .bak.
        if countRows() > 0 {
            moveToBackup(json)
            AppLogger.shared.log("Legacy JSON redundant (rows exist) — moved to .bak", category: .app)
            return
        }

        let items: [Transcription]
        do {
            let data = try Data(contentsOf: json)
            items = try decoder.decode([Transcription].self, from: data)
        } catch {
            AppLogger.shared.log("Legacy JSON present but unreadable — keeping file",
                                 level: .error, category: .app)
            migrationOutcome = .failed(String(describing: error))
            return
        }
        items.forEach { upsert($0) }
        moveToBackup(json)
        migrationOutcome = .migrated(backup: json.deletingLastPathComponent().appendingPathComponent("transcriptions.json.bak"))
        AppLogger.shared.log("Migrated \(items.count) transcriptions to SQLite", category: .app)
    }

    private func moveToBackup(_ json: URL) {
        let backup = json.deletingLastPathComponent().appendingPathComponent("transcriptions.json.bak")
        let fm = FileManager.default
        if fm.fileExists(atPath: backup.path) {
            try? fm.removeItem(at: backup)
        }
        try? fm.moveItem(at: json, to: backup)
    }
}
