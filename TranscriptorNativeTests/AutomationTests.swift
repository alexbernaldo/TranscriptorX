import XCTest
@testable import TranscriptorNative

final class AutomationTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private var document: Transcription {
        Transcription(title: "Reunión: \"plan\" 1/2", text: "Hola", language: "es", duration: 65, createdAt: Date(timeIntervalSince1970: 1_790_000_000),
                      segments: [TranscriptionSegment(startTime: 0, endTime: 2, text: "Hola", speaker: 0)], aiTags: ["plan de obra"], speakerNames: ["0": "Marta"])
    }

    func testANoteNeverReplacesAnother() throws {
        let first = try NotesDestination.save(document, in: folder, withTranscript: true)
        try "mis cambios".write(to: first, atomically: true, encoding: .utf8)
        let second = try NotesDestination.save(document, in: folder, withTranscript: false)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "mis cambios")
        XCTAssertFalse(first.lastPathComponent.contains(":") || first.lastPathComponent.contains("\""))
        XCTAssertThrowsError(try NotesDestination.save(document, in: folder.appendingPathComponent("no"), withTranscript: true))
    }

    func testTheNoteHasItsProperties() {
        let text = NotesDestination.file(for: document, withTranscript: true)
        XCTAssertTrue(text.hasPrefix("---\ntitle: \"Reunión: \\\"plan\\\" 1/2\"\ndate: 2026-"))
        XCTAssertTrue(text.contains("speakers: [\"Marta\"]\ntags: [\"plan-de-obra\"]\n---\n"))
        XCTAssertTrue(text.contains("**Marta** (00:00)\n\nHola"))
    }

    func testTheDayIsTheOneOfTheMac() {
        let late = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 0, minute: 20))!
        XCTAssertEqual(late.isoDay, "2026-12-26")
    }

    func testAnEditedTextKeepsItsSpaces() {
        XCTAssertEqual(SelectionEditor.clean("<text>\nHola.\n</text>", like: "hola a todos \n"), "Hola. \n")
        XCTAssertEqual(SelectionEditor.clean("«Hola»", like: "hola"), "Hola")
        XCTAssertEqual(SelectionEditor.clean("«Hola»", like: "«hola»"), "«Hola»")
        XCTAssertNil(SelectionEditor.clean(" \n", like: "hola"))
    }

    func testTheShortcutToEditIsTheOneOfDictationWithShift() {
        XCTAssertEqual(DictationShortcut.standard.forEditing?.keyCode, DictationShortcut.standard.keyCode)
        XCTAssertNil(DictationShortcut.standard.forEditing?.forEditing)
    }

    func testAgentsOnlyRead() async {
        for tool in ["delete_transcription", "", "write"] {
            do { _ = try await HistoryTools.run(tool, [:]); XCTFail(tool) } catch {}
        }
        do { _ = try await HistoryTools.run("read_transcription", ["id": UUID().uuidString]); XCTFail("it does not exist") } catch {}
        UserDefaults.standard.removeObject(forKey: HistoryTools.isOnKey)
        XCTAssertFalse(HistoryTools.isOn)
    }

    /// `TX_EDITS=<report>`: with the model of Apple.
    func testMeasuresTheEdits() async throws {
        guard let output = ProcessInfo.processInfo.environment["TX_EDITS"], AppleFoundationClient.isReady else { throw XCTSkip("needs TX_EDITS") }
        let text = "Hola equipo, os escribo porque el viernes 14 no voy a poder asistir a la reunión que teníamos prevista, ya que tengo una cita médica que no puedo cambiar."
        var lines: [String] = []
        for order in ["hazlo más corto", "tradúcelo al inglés", "ponlo más formal", "cambia el viernes 14 por el lunes 17"] {
            let start = Date()
            let edited = try? await SelectionEditor.edit(text, as: order, with: AppleFoundationClient())
            lines.append("\(order)\t\(Int(Date().timeIntervalSince(start) * 1000)) ms\t\(edited ?? "-")")
        }
        try lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}
