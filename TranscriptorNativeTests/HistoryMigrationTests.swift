import SQLite3
import XCTest
@testable import TranscriptorNative

/// The history of version 4 opened by this one.
final class HistoryMigrationTests: XCTestCase {
    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("transcriptions.sqlite") }
    private var backup: URL { directory.appendingPathComponent("transcriptions-v2.backup.sqlite") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testKeepsOrderSearchAndTrash() throws {
        let documents = Self.documents
        let trashed = Array(documents[10..<15])
        try createVersion2(documents, trashed: Set(trashed.map(\.id)))

        for attempt in 1...2 {
            let database = TranscriptionDatabase(storageDirectory: directory)
            let active = documents.filter { !trashed.contains($0) }
            XCTAssertEqual(database.items().map(\.id), active.map(\.id), "before completing the rows")
            XCTAssertEqual(database.completeOldRows(), attempt == 1)
            XCTAssertEqual(database.items(), active.map(HistoryItem.init))
            XCTAssertEqual(Set(database.trash().map(\.title)), Set(trashed.map(\.title)))
            XCTAssertEqual(database.search(matching: "número 42").map(\.item.id), [documents[42].id])
            XCTAssertEqual(database.search(matching: "número 42").first?.text, documents[42].text)
            XCTAssertTrue(database.search(matching: "número 12").isEmpty, "in the trash")
            XCTAssertEqual(database.find(id: documents[42].id), documents[42])
        }
    }

    func testKeepsACopyThatCanBeUsed() throws {
        let documents = Self.documents
        try createVersion2(documents, trashed: [])
        _ = TranscriptionDatabase(storageDirectory: directory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))

        let restored = directory.appendingPathComponent("restored", isDirectory: true)
        try FileManager.default.createDirectory(at: restored, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: backup, to: restored.appendingPathComponent("transcriptions.sqlite"))
        let copy = TranscriptionDatabase(storageDirectory: restored)
        XCTAssertEqual(copy.items().map(\.id), documents.map(\.id))
        XCTAssertEqual(copy.search(matching: "número 7").map(\.item.id), [documents[7].id])
    }

    func testANewHistoryNeedsNoCopy() throws {
        let database = TranscriptionDatabase(storageDirectory: directory)
        database.upsert(Self.documents[0])
        XCTAssertEqual(try contents(), ["transcriptions.sqlite"])
        XCTAssertFalse(database.completeOldRows())
    }

    /// An earlier version of the app can go on using the same history.
    func testCompletesWhatAnEarlierVersionSaves() throws {
        var document = Self.documents[3]
        let database = TranscriptionDatabase(storageDirectory: directory)
        database.upsert(document)
        document.segments?.append(TranscriptionSegment(startTime: 9, endTime: 10, text: "otro", speaker: 5, isFavorite: true))
        try run { try Self.insertVersion2(document, into: $0, trashed: false) }
        XCTAssertEqual(database.items().first?.speakerCount, 0)
        XCTAssertTrue(database.completeOldRows())
        XCTAssertEqual(database.items(), [HistoryItem(document)])
    }

    /// A document that cannot be read stays in the file but out of the list, as before.
    func testLeavesOutWhatCannotBeRead() throws {
        let documents = Array(Self.documents[0..<2])
        try createVersion2(documents, trashed: [])
        try run { XCTAssertEqual(sqlite3_exec($0, "UPDATE transcriptions SET payload = '{}' WHERE title = 'Documento 0';", nil, nil, nil), SQLITE_OK) }
        let database = TranscriptionDatabase(storageDirectory: directory)
        XCTAssertTrue(database.completeOldRows())
        XCTAssertEqual(database.items().map(\.id), [documents[1].id])
        XCTAssertFalse(database.completeOldRows())
    }

    func testChangingAFavoriteKeepsTheSearch() throws {
        let database = TranscriptionDatabase(storageDirectory: directory)
        var document = Self.documents[1]
        database.upsert(document)
        document.isFavorite = true
        database.upsert(document)
        XCTAssertEqual(database.search(matching: "número 1").count, 1)
        document.title = "Otro título"
        database.upsert(document)
        XCTAssertTrue(database.search(matching: "Documento").isEmpty)
        XCTAssertEqual(database.search(matching: "Otro título").count, 1)
        database.removeForever(id: document.id)
        XCTAssertTrue(database.search(matching: "número").isEmpty)
    }

    // MARK: Version 2

    /// From the newest to the oldest.
    private static let documents: [Transcription] = (0..<60).map { index in
        let segments = (0..<3).map {
            TranscriptionSegment(startTime: Double($0), endTime: Double($0) + 1, text: "frase \($0) del número \(index)",
                                 speaker: $0 % (index % 3 + 1), isFavorite: index % 7 == 0 && $0 == 1)
        }
        return Transcription(
            title: "Documento \(index)", text: segments.map(\.text).joined(separator: " "), duration: 3,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000 - Double(index) * 60),
            sourceURL: index % 5 == 0 ? URL(string: "https://example.com/\(index)") : URL(fileURLWithPath: "/tmp/\(index).m4a"),
            segments: segments)
    }

    private func contents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") }
    }

    private func run(_ work: (OpaquePointer) throws -> Void) throws {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &handle), SQLITE_OK)
        defer { sqlite3_close(handle) }
        try work(try XCTUnwrap(handle))
    }

    private func createVersion2(_ documents: [Transcription], trashed: Set<UUID>) throws {
        try run { db in
            XCTAssertEqual(sqlite3_exec(db, """
                PRAGMA journal_mode=WAL;
                CREATE TABLE transcriptions (
                    id TEXT PRIMARY KEY, payload TEXT NOT NULL, title TEXT NOT NULL,
                    created_at REAL NOT NULL, duration REAL NOT NULL,
                    is_favorite INTEGER NOT NULL, language TEXT NOT NULL, deleted_at REAL, model_id TEXT, engine TEXT);
                CREATE VIRTUAL TABLE transcriptions_fts USING fts5(title, text, content='');
                PRAGMA user_version = 2;
                """, nil, nil, nil), SQLITE_OK)
            for document in documents { try Self.insertVersion2(document, into: db, trashed: trashed.contains(document.id)) }
        }
    }

    /// The statements of version 4.1.
    private static func insertVersion2(_ document: Transcription, into db: OpaquePointer, trashed: Bool) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let payload = try XCTUnwrap(String(data: encoder.encode(document), encoding: .utf8))
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }
        let sql = """
            INSERT OR REPLACE INTO transcriptions (id, payload, title, created_at, duration, is_favorite, language, deleted_at)
            VALUES (\(quoted(document.id.uuidString)), \(quoted(payload)), \(quoted(document.title)),
                    \(document.createdAt.timeIntervalSince1970), \(document.duration), 0, 'es', \(trashed ? "1000" : "NULL"));
            INSERT INTO transcriptions_fts(rowid, title, text)
            VALUES (last_insert_rowid(), \(quoted(document.title)), \(quoted(document.text)));
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }
}
