import XCTest
@testable import TranscriptorNative

final class DocumentSaverTests: XCTestCase {
    /// What the saver writes, in order.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Transcription] = []
        var fails = false
        var written: [Transcription] { lock.withLock { stored } }

        func write(_ transcription: Transcription) -> Bool {
            lock.withLock {
                guard !fails else { return false }
                stored.append(transcription)
                return true
            }
        }
    }

    func testManyEditsAreOneWriteWithTheLastOne() {
        let log = Log()
        let saver = DocumentSaver(delay: 0.05, write: log.write)
        var document = Transcription(title: "Clase", text: "")
        let isWritten = expectation(description: "written")
        for number in 1...100 {
            document.text = "edición \(number)"
            saver.schedule(document) { if $0 { isWritten.fulfill() } }
        }
        XCTAssertEqual(saver.pending(document.id)?.text, "edición 100")
        wait(for: [isWritten], timeout: 5)
        XCTAssertEqual(log.written.map(\.text), ["edición 100"])
        XCTAssertNil(saver.pending(document.id))
    }

    func testFlushWritesEverythingInOrder() {
        let log = Log()
        let saver = DocumentSaver(delay: 60, write: log.write)
        let documents = (0..<5).map { Transcription(title: "\($0)", text: "") }
        documents.forEach { saver.schedule($0) }
        saver.schedule(documents[1])
        XCTAssertEqual(saver.flush(), Dictionary(uniqueKeysWithValues: documents.map { ($0.id, true) }))
        XCTAssertEqual(log.written, documents)
        XCTAssertEqual(saver.flush(), [:])
    }

    /// The editor hears about a failure, and the change is not lost.
    func testAFailedChangeIsTriedAgain() {
        let log = Log()
        log.fails = true
        let saver = DocumentSaver(delay: 60, write: log.write)
        let document = Transcription(title: "Clase", text: "uno")
        var results: [Bool] = []
        saver.schedule(document) { results.append($0) }
        XCTAssertEqual(saver.flush(), [document.id: false])
        XCTAssertNotNil(saver.pending(document.id))
        log.fails = false
        XCTAssertEqual(saver.flush(), [document.id: true])
        XCTAssertEqual(results, [false, true])
        XCTAssertEqual(log.written, [document])
    }

    func testADeletedDocumentIsNotWritten() {
        let log = Log()
        let saver = DocumentSaver(delay: 60, write: log.write)
        let document = Transcription(title: "Clase", text: "")
        saver.schedule(document)
        saver.discard(document.id)
        XCTAssertEqual(saver.flush(), [:])
        XCTAssertTrue(log.written.isEmpty)
    }
}
