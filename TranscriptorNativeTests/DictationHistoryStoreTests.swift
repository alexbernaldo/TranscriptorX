import XCTest
@testable import TranscriptorNative

@MainActor
final class DictationHistoryStoreTests: XCTestCase {

    private var tempDirectory: URL!
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        fileURL = tempDirectory.appendingPathComponent("dictation-history.json")
        DictationPreferences.retention = .ephemeral
    }

    override func tearDown() {
        DictationPreferences.retention = .ephemeral
        try? FileManager.default.removeItem(at: tempDirectory)
        super.tearDown()
    }

    func testEphemeralNeverWritesToDisk() {
        DictationPreferences.retention = .ephemeral
        let store = DictationHistoryStore(fileURL: fileURL)

        let entry = DictationEntry(date: Date(), text: "Hola mundo", rawText: "Hola mundo", appName: "Notes", language: "es")
        store.add(entry)

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testPurgeRemovesEntriesOlderThanRetention() {
        DictationPreferences.retention = .hour
        let fixedNow = Date()
        var simulatedNow = fixedNow
        let store = DictationHistoryStore(fileURL: fileURL, now: { simulatedNow })

        // 2 hours ago (7200 seconds ago) -> older than 3600s
        let oldEntry = DictationEntry(
            id: UUID(),
            date: fixedNow.addingTimeInterval(-7200),
            text: "Hace dos horas",
            rawText: nil,
            appName: nil,
            language: "es"
        )
        // 10 minutes ago (600 seconds ago) -> within 3600s
        let recentEntry = DictationEntry(
            id: UUID(),
            date: fixedNow.addingTimeInterval(-600),
            text: "Hace diez minutos",
            rawText: nil,
            appName: nil,
            language: "es"
        )

        store.add(oldEntry)
        store.add(recentEntry)

        XCTAssertEqual(store.entries.count, 2)

        store.purge()

        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.entries.first?.id, recentEntry.id)
        XCTAssertEqual(store.entries.first?.text, "Hace diez minutos")
    }

    func testPersistsAndReloadsNewestFirst() {
        DictationPreferences.retention = .day
        let store1 = DictationHistoryStore(fileURL: fileURL)

        let date1 = Date(timeIntervalSince1970: 1000)
        let date2 = Date(timeIntervalSince1970: 2000)

        let entry1 = DictationEntry(date: date1, text: "Primero", language: "es")
        let entry2 = DictationEntry(date: date2, text: "Segundo", language: "es")

        store1.add(entry1)
        store1.add(entry2)

        XCTAssertEqual(store1.entries.count, 2)
        XCTAssertEqual(store1.entries[0].text, "Segundo")
        XCTAssertEqual(store1.entries[1].text, "Primero")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        let store2 = DictationHistoryStore(fileURL: fileURL)
        XCTAssertEqual(store2.entries.count, 2)
        XCTAssertEqual(store2.entries[0].text, "Segundo")
        XCTAssertEqual(store2.entries[1].text, "Primero")
        XCTAssertEqual(store2.entries[0].date, entry2.date)
        XCTAssertEqual(store2.entries[1].date, entry1.date)
    }

    func testCapsAtOneThousandEntries() {
        DictationPreferences.retention = .month
        let store = DictationHistoryStore(fileURL: fileURL)

        for i in 1...1001 {
            let entry = DictationEntry(date: Date(), text: "Dictado \(i)", language: "es")
            store.add(entry)
        }

        XCTAssertEqual(store.entries.count, 1000)
        XCTAssertEqual(store.entries.first?.text, "Dictado 1001")
        XCTAssertEqual(store.entries.last?.text, "Dictado 2")
        // Dictado 1 (oldest) was dropped
        XCTAssertFalse(store.entries.contains { $0.text == "Dictado 1" })
    }

    func testRemoveAndClear() {
        DictationPreferences.retention = .hour
        let store = DictationHistoryStore(fileURL: fileURL)

        let entry1 = DictationEntry(text: "Uno", language: "es")
        let entry2 = DictationEntry(text: "Dos", language: "es")

        store.add(entry1)
        store.add(entry2)
        XCTAssertEqual(store.entries.count, 2)

        store.remove(id: entry1.id)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.entries.first?.id, entry2.id)

        // Reload to verify disk update
        let storeReloaded = DictationHistoryStore(fileURL: fileURL)
        XCTAssertEqual(storeReloaded.entries.count, 1)

        storeReloaded.clear()
        XCTAssertTrue(storeReloaded.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testChangingRetentionToEphemeralPurgesFile() {
        DictationPreferences.retention = .hour
        let store = DictationHistoryStore(fileURL: fileURL)
        store.startPurgeTimer()

        let entry = DictationEntry(text: "Frase temporal", language: "es")
        store.add(entry)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        // Change retention to ephemeral and purge
        DictationPreferences.retention = .ephemeral
        store.purge()

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }
}
