import XCTest
@testable import TranscriptorNative

final class SubtitleCueBuilderTests: XCTestCase {

    func testOverlappingAutoCaptionsAreClipped() {
        // Cues automáticos de YouTube que se solapan en el tiempo
        let cues = [
            SubtitleCue(start: 1.0, duration: 4.0, text: "Hola"),    // 1.0 -> 5.0 (debe recortarse a 3.0)
            SubtitleCue(start: 3.0, duration: 3.0, text: "mundo"),   // 3.0 -> 6.0 (debe recortarse a 5.5)
            SubtitleCue(start: 5.5, duration: 2.0, text: "final")    // 5.5 -> 7.5 (último cue)
        ]

        let segments = SubtitleCueBuilder.segments(from: cues)
        XCTAssertEqual(segments.count, 3)

        // Segment 0
        XCTAssertEqual(segments[0].startTime, 1.0, accuracy: 1e-4)
        XCTAssertEqual(segments[0].endTime, 3.0, accuracy: 1e-4)
        XCTAssertEqual(segments[0].text, "Hola")

        // Segment 1
        XCTAssertEqual(segments[1].startTime, 3.0, accuracy: 1e-4)
        XCTAssertEqual(segments[1].endTime, 5.5, accuracy: 1e-4)
        XCTAssertEqual(segments[1].text, "mundo")

        // Segment 2
        XCTAssertEqual(segments[2].startTime, 5.5, accuracy: 1e-4)
        XCTAssertEqual(segments[2].endTime, 7.5, accuracy: 1e-4)
        XCTAssertEqual(segments[2].text, "final")

        // Duración mínima de 0.05 s cuando los cues están extremadamente pegados
        let closeCues = [
            SubtitleCue(start: 1.0, duration: 3.0, text: "Primero"),
            SubtitleCue(start: 1.02, duration: 2.0, text: "Segundo")
        ]
        let closeSegments = SubtitleCueBuilder.segments(from: closeCues)
        XCTAssertEqual(closeSegments.count, 2)
        XCTAssertEqual(closeSegments[0].startTime, 1.0, accuracy: 1e-4)
        XCTAssertEqual(closeSegments[0].endTime, 1.05, accuracy: 1e-4) // max(1.0 + 0.05, 1.02) = 1.05
    }

    func testJSON3ParsingUsesMilliseconds() {
        let jsonString = """
        {
            "wireMagic": "pb3",
            "events": [
                {
                    "tStartMs": 1500,
                    "dDurationMs": 2000,
                    "segs": [
                        { "utf8": "Hola" },
                        { "utf8": " mundo" }
                    ]
                }
            ]
        }
        """
        guard let data = jsonString.data(using: .utf8) else {
            XCTFail("Failed to convert JSON string to data")
            return
        }

        let cues = SubtitleCueBuilder.cues(fromJSON3: data)
        XCTAssertEqual(cues.count, 1)
        XCTAssertEqual(cues[0].start, 1.5, accuracy: 1e-4)
        XCTAssertEqual(cues[0].duration, 2.0, accuracy: 1e-4)
        XCTAssertEqual(cues[0].text, "Hola mundo")
    }

    func testParsingDecodesEntities() {
        let cues = SubtitleCueBuilder.cues(fromJSON3: Data(#"{"events": [{"tStartMs": 0, "dDurationMs": 2000, "segs": [{"utf8": "It&amp;#39;s &amp;amp; &quot;great&quot; &lt;here&gt; &amp;apos;now&amp;apos; &#39;test&#39;"}]}]}"#.utf8))
        XCTAssertEqual(cues.map(\.text), ["It's & \"great\" <here> 'now' 'test'"])
        XCTAssertEqual(SubtitleCueBuilder.segments(from: cues).map(\.text), cues.map(\.text))
    }

    func testEmptyAndNewlineCuesAreDropped() {
        // En JSON3
        let jsonString = """
        {
            "events": [
                { "tStartMs": 1000, "dDurationMs": 1000, "segs": [{ "utf8": "\\n" }] },
                { "tStartMs": 2000, "dDurationMs": 1000, "segs": [{ "utf8": "   " }] },
                { "tStartMs": 3000, "dDurationMs": 1000, "segs": [] },
                { "tStartMs": 4000, "dDurationMs": 1000, "segs": [{ "utf8": "Válido" }] }
            ]
        }
        """
        let jsonData = jsonString.data(using: .utf8)!
        let jsonCues = SubtitleCueBuilder.cues(fromJSON3: jsonData)
        XCTAssertEqual(jsonCues.count, 1)
        XCTAssertEqual(jsonCues[0].text, "Válido")

        // En segments(from:)
        let mixedCues = [
            SubtitleCue(start: 1.0, duration: 1.0, text: ""),
            SubtitleCue(start: 2.0, duration: 1.0, text: "\n"),
            SubtitleCue(start: 3.0, duration: 1.0, text: "   \n\r  "),
            SubtitleCue(start: 4.0, duration: 1.0, text: "Válido")
        ]
        let segments = SubtitleCueBuilder.segments(from: mixedCues)
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].text, "Válido")
    }

    func testYouTubeLanguageNormalizationAndDocumentMetadata() {
        let cues = [
            SubtitleCue(start: 0.0, duration: 2.0, text: "Hola"),
            SubtitleCue(start: 2.0, duration: 3.0, text: "mundo")
        ]
        let segments = SubtitleCueBuilder.segments(from: cues)
        let duration = segments.last?.endTime ?? 0
        XCTAssertEqual(duration, 5.0)

        // Normalización de idioma: "es-419" -> "es"
        let lang419 = "es-419"
        let normalized = String(lang419.split(separator: "-").first ?? Substring(lang419))
        XCTAssertEqual(normalized, "es")

        let doc = Transcription(
            title: "youtube.com",
            text: segments.map(\.text).joined(separator: " "),
            language: normalized,
            duration: duration,
            segments: segments,
            modelId: nil,
            engine: "youtube"
        )
        XCTAssertEqual(doc.engine, "youtube")
        XCTAssertNil(doc.modelId)
        XCTAssertEqual(doc.segments?.count, 2)
        XCTAssertEqual(doc.text, "Hola mundo")
    }
}
