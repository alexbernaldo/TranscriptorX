import XCTest
@testable import TranscriptorNative

final class SentenceBoundaryTests: XCTestCase {
    private func count(_ text: String, _ language: String) -> Int { SentenceBoundary.ends(in: text, language: language).count }
    private func ends(_ text: String, _ language: String, next: String? = nil) -> Bool { SentenceBoundary.endsSentence(text, next: next, language: language) }

    func testAnAbbreviationDoesNotEndASentence() {
        XCTAssertEqual(count("Habló el Dr. Pérez. Luego se fue.", "es"), 2)
        XCTAssertEqual(count("J. R. R. Tolkien wrote it.", "en"), 1)
        XCTAssertEqual(count("Vino de EE. UU. Ayer.", "es"), 1)
        XCTAssertFalse(ends("Sr.", "es"))
        XCTAssertFalse(ends("Sr.\"", "es"))
        for language in ["auto", "de"] { XCTAssertFalse(ends("Sra.", language)) }
        XCTAssertTrue(ends("Sra.", "en"))
    }

    func testNoIsOnlyAnAbbreviationInEnglishBeforeANumber() {
        XCTAssertEqual(count("Dije que no. Y ya.", "es"), 2)
        XCTAssertEqual(count("See No. 5 now.", "en"), 1)
        XCTAssertEqual(count("He said no. Then he left.", "en"), 2)
        XCTAssertFalse(ends("No.", "en", next: "5"))
    }

    func testAStopInsideANumberAnAddressOrBeforeASmallLetterDoesNotEndIt() {
        XCTAssertEqual(count("Cuesta 3.5 euros en www.tienda.com ahora.", "es"), 1)
        XCTAssertEqual(count("Tomates, pan, etc. y poco más.", "es"), 1)
        XCTAssertEqual(count("Tomates, pan, etc. Luego fui a casa.", "es"), 2)
        XCTAssertEqual(count("Pues... no sé.", "es"), 1)
        XCTAssertEqual(count("Pues... No sé.", "es"), 2)
    }

    func testClosersAndOtherScripts() {
        XCTAssertTrue(ends("He said \"stop.\"", "en"))
        XCTAssertTrue(ends("¿Vienes?", "es"))
        XCTAssertTrue(ends("Fin.»", "es"))
        XCTAssertEqual(count("你好。我很好。", "zh"), 2)
        XCTAssertEqual(count("वह आया। वह गया।", "hi"), 2)
        XCTAssertFalse(ends("casa", "es"))
        XCTAssertFalse(ends("", "es"))
        XCTAssertTrue(ends("casa.", "es"))
    }
}
