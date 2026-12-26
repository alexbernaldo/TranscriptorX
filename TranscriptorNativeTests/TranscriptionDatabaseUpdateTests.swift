import XCTest
@testable import TranscriptorNative

final class TranscriptionDatabaseUpdateTests: XCTestCase {
    private var directory: URL!
    private var database: TranscriptionDatabase!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = TranscriptionDatabase(storageDirectory: directory)
    }

    override func tearDownWithError() throws {
        database = nil
        try FileManager.default.removeItem(at: directory)
    }

    func testUpdatesOfDifferentFieldsAreBothKept() throws {
        let transcription = Transcription(title: "Clase", text: "uno")
        database.upsert(transcription)

        XCTAssertNotNil(database.update(id: transcription.id) { $0.aiSummary = "resumen" })
        XCTAssertNotNil(database.update(id: transcription.id) { $0.aiTags = ["ia"] })

        let stored = try XCTUnwrap(database.find(id: transcription.id))
        XCTAssertEqual(stored.aiSummary, "resumen")
        XCTAssertEqual(stored.aiTags, ["ia"])
        XCTAssertEqual(stored.text, "uno")
    }

    func testUpdateKeepsAnEditSavedJustBefore() throws {
        var transcription = Transcription(title: "Clase", text: "antes")
        database.upsert(transcription)
        transcription.text = "editado"
        database.upsert(transcription)

        _ = database.update(id: transcription.id) { $0.aiSummary = "resumen" }

        XCTAssertEqual(database.find(id: transcription.id)?.text, "editado")
        XCTAssertEqual(database.search(matching: "editado").map(\.item.id), [transcription.id])
        XCTAssertTrue(database.search(matching: "antes").isEmpty)
    }

    func testUpdateLeavesOtherDocumentsAndTheTrashAlone() throws {
        let kept = Transcription(title: "Otra", text: "dos")
        let trashed = Transcription(title: "Borrada", text: "tres")
        database.upsert(kept)
        database.upsert(trashed)
        database.setDeleted(id: trashed.id, at: Date(timeIntervalSince1970: 1_000))

        _ = database.update(id: trashed.id) { $0.isFavorite.toggle() }

        XCTAssertEqual(database.items().map(\.id), [kept.id])
        XCTAssertEqual(database.trash().first?.deletedAt, Date(timeIntervalSince1970: 1_000))
        XCTAssertNil(database.update(id: UUID()) { $0.title = "nada" })
    }
}
