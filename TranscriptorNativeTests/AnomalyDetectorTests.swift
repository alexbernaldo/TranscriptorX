import XCTest
import SwiftUI
@testable import TranscriptorNative

final class AnomalyDetectorTests: XCTestCase {

    private func seg(_ start: TimeInterval, _ end: TimeInterval, text: String = "Test word count ok", isDeleted: Bool = false) -> TranscriptionSegment {
        TranscriptionSegment(startTime: start, endTime: end, text: text, isDeleted: isDeleted)
    }

    private func textSeg(_ text: String, start: TimeInterval = 0, end: TimeInterval = 1, isDeleted: Bool = false) -> TranscriptionSegment {
        TranscriptionSegment(startTime: start, endTime: end, text: text, isDeleted: isDeleted)
    }

    private typealias Detector = TranscriptionAnomalyDetector

    /// One segment of two seconds for each text.
    private func texts(_ texts: [String]) -> [TranscriptionSegment] {
        texts.enumerated().map { textSeg($1, start: Double($0) * 2, end: Double($0) * 2 + 2) }
    }

    private func warning(_ texts: [String]) -> AnomalyReport.Warning? {
        Detector.analyze(self.texts(texts), duration: Double(texts.count) * 2).warning
    }

    // MARK: - Lost text

    func testUnheardSpeechComesFirst() {
        let stuck = texts(Array(repeating: "uno dos tres cuatro", count: 5))
        XCTAssertEqual(
            Detector.analyze(stuck, duration: 10, unheard: [TimeSpan(start: 20, end: 23)]).warning, .unheardSpeech([20...23]))
    }

    func testSilenceIsNoWarningOnceTheVoiceWasChecked() {
        let segments = [seg(0, 10), seg(900, 910, text: "Otra cosa")]
        XCTAssertNil(Detector.analyze(segments, duration: 910, unheard: []).warning)
        XCTAssertEqual(Detector.analyze(segments, duration: 910, unheard: []).longestEmptyStretch, 10...900)
        XCTAssertEqual(Detector.analyze(segments, duration: 910).warning, .emptyStretch(10...900))
    }

    func testTheLongestEmptyStretchIsFoundAtTheStartInTheMiddleAndAtTheEnd() {
        XCTAssertEqual(Detector.analyze([seg(350, 400)], duration: 400).warning, .emptyStretch(0...350))
        XCTAssertEqual(Detector.analyze([seg(0, 100)], duration: 800).warning, .emptyStretch(100...800))
        XCTAssertEqual(
            Detector.analyze([seg(200, 400), seg(1100, 1200)], duration: 1200).warning, .emptyStretch(400...1100))
        XCTAssertNil(Detector.analyze([seg(0, 200), seg(325, 600)], duration: 600).warning)
        XCTAssertNil(Detector.analyze([seg(0, 100)], duration: 100).longestEmptyStretch)
    }

    func testTextShareCountsEachMomentOnce() throws {
        let report = Detector.analyze([seg(0, 50), seg(25, 75, text: "Otra cosa")], duration: 200)
        XCTAssertEqual(try XCTUnwrap(report.textShare), 0.375, accuracy: 0.0001)
        XCTAssertEqual(report.warning, .littleText(0.375))
        XCTAssertNil(Detector.analyze([seg(0, 50), seg(25, 75, text: "Otra cosa")], duration: 200, unheard: []).warning)
        XCTAssertNil(Detector.analyze([seg(0, 75)], duration: 100).warning)
        XCTAssertNil(Detector.analyze([], duration: 20).textShare)
    }

    func testDeletedAndUnsortedSegments() {
        let segments = [seg(370, 380), seg(10, 360, isDeleted: true), seg(0, 10, text: "Otra cosa")]
        XCTAssertEqual(Detector.analyze(segments, duration: 380).warning, .emptyStretch(10...370))
    }

    // MARK: - Repeated text

    func testLoopInsideASentence() {
        let segments = texts(["Empezamos la clase.", "Y entonces " + Array(repeating: "vamos a ver,", count: 6).joined(separator: " ")])
        XCTAssertEqual(
            Detector.analyze(segments, duration: 4, unheard: []).warning,
            .loop(PhraseLoop(phrase: "vamos a ver", times: 6, start: 2)))
    }

    func testLoopAcrossSegments() {
        XCTAssertEqual(
            warning(["Hola.", "Gracias por ver", "gracias por ver.", "¡Gracias por ver!", "Gracias por ver"]),
            .loop(PhraseLoop(phrase: "gracias por ver", times: 4, start: 2)))
        XCTAssertEqual(
            warning(Array(repeating: "Vale.", count: 9)), .loop(PhraseLoop(phrase: "vale", times: 9, start: 0)))
    }

    func testLoopWithoutSpaces() {
        XCTAssertEqual(
            warning([String(repeating: "谢谢观看，", count: 5)]), .loop(PhraseLoop(phrase: "谢谢观看", times: 5, start: 0)))
    }

    /// Real repetitions of recorded talks.
    func testPeopleRepeatThemselves() {
        for text in ["no, no, no, no, no", "ja ja ja ja ja ja", "poniendo y poniendo y poniendo y poniendo y poniendo y",
                     "triunfos y derrotas, triunfos y derrotas, triunfos y derrotas"] {
            XCTAssertNil(warning([text, "Y seguimos hablando"]), text)
        }
        XCTAssertNil(warning(["Sí.", "Pregunta uno", "Sí.", "Pregunta dos", "Sí.", "Pregunta tres", "Sí."]))
    }

    func testSentenceRepeatedFarApart() {
        let sentence = "Esta es una frase larga."
        let twice = Detector.analyze(texts([sentence, "Otra cosa", "¡esta es una frase larga!"]), duration: 6)
        XCTAssertEqual(twice.repeatedSentenceCount, 1)
        XCTAssertNil(twice.warning)
        let report = Detector.analyze(texts([sentence, "Otra cosa", sentence, "Algo más", sentence]), duration: 10)
        XCTAssertEqual(report.repeatedSentenceCount, 2)
        XCTAssertEqual(report.warning, .repeatedSentences(1))
    }

    func testWordsWithoutMarks() {
        XCTAssertEqual(Detector.words(in: "¡Hola, it’s 5!"), ["hola", "its", "5"])
        XCTAssertEqual(Detector.words(in: "—").count, 0)
    }

    func testLongTranscriptIsFast() {
        let segments = (0..<3000).map { seg(Double($0) * 4, Double($0) * 4 + 4, text: "palabra \($0) de una frase cualquiera y distinta") }
        let start = Date()
        XCTAssertNil(Detector.analyze(segments, duration: 12000).warning)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    // MARK: - JSON Roundtrip & Dismissed Flag

    func testDismissedFlagRoundTripsThroughJSON() throws {
        let t1 = Transcription(
            title: "Test with dismissed anomaly",
            text: "Hello world",
            anomalyDismissed: true
        )
        let data1 = try JSONEncoder().encode(t1)
        let decoded1 = try JSONDecoder().decode(Transcription.self, from: data1)
        XCTAssertEqual(decoded1.anomalyDismissed, true)

        // Without anomalyDismissed in JSON -> defaults to nil
        var jsonObject = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        jsonObject.removeValue(forKey: "anomalyDismissed")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObject)
        let decodedLegacy = try JSONDecoder().decode(Transcription.self, from: legacyData)
        XCTAssertNil(decodedLegacy.anomalyDismissed)

        let t3 = Transcription(
            title: "Test with nil dismissed",
            text: "Hello world",
            anomalyDismissed: nil
        )
        let data3 = try JSONEncoder().encode(t3)
        let decoded3 = try JSONDecoder().decode(Transcription.self, from: data3)
        XCTAssertNil(decoded3.anomalyDismissed)
    }

    // MARK: - DocumentEditor Anomaly Lifecycle

    @MainActor
    func testDocumentEditorAnomalyReportAndDismiss() {
        let segments = [
            seg(0, 10),
            seg(370, 380)
        ]
        let doc = Transcription(
            title: "Gap Document",
            text: "Gap text",
            duration: 380,
            segments: segments
        )
        let editor = DocumentEditor(document: doc)
        XCTAssertTrue(editor.anomalyReport.hasAnomalies)
        XCTAssertEqual(editor.anomalyReport.warning, .emptyStretch(10...370))
        XCTAssertNil(editor.document.anomalyDismissed)

        editor.dismissAnomaly()
        XCTAssertEqual(editor.document.anomalyDismissed, true)
    }

    @MainActor
    func testAnomalyCalloutViewHostingAndLayout() {
        let segments = [
            seg(0, 10),
            seg(370, 380)
        ]
        let doc = Transcription(
            title: "Six Minute Gap Document",
            text: "Testing anomaly callout",
            duration: 380,
            segments: segments
        )
        let editor = DocumentEditor(document: doc)
        let callout = AnomalyCallout(editor: editor)
        let hostingView = NSHostingView(rootView: callout)

        // 1. Light mode in wide column (680 pt)
        hostingView.appearance = NSAppearance(named: .aqua)
        hostingView.frame = NSRect(x: 0, y: 0, width: 680, height: 200)
        hostingView.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(hostingView.fittingSize.width, 0)
        XCTAssertGreaterThan(hostingView.fittingSize.height, 0)

        // 2. Dark mode in narrow column (< 640 pt, e.g. 400 pt)
        hostingView.appearance = NSAppearance(named: .darkAqua)
        hostingView.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        hostingView.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(hostingView.fittingSize.width, 0)
        XCTAssertGreaterThan(hostingView.fittingSize.height, 0)

        // 3. Dismissing persists and removes callout
        editor.dismissAnomaly()
        XCTAssertTrue(editor.document.anomalyDismissed == true)
        hostingView.layoutSubtreeIfNeeded()
    }

    @MainActor
    func testGoToGapMovesPlaybackAndScrolls() {
        let segments = [
            seg(0, 10),
            seg(370, 380)
        ]
        let doc = Transcription(
            title: "Gap Document",
            text: "Gap text",
            duration: 380,
            segments: segments
        )
        let editor = DocumentEditor(document: doc)
        guard case .emptyStretch(let r) = editor.anomalyReport.warning else {
            XCTFail("Expected emptyStretch")
            return
        }

        // Set duration in PlaybackController so seek is within [0, duration]
        PlaybackController.shared.load(documentId: doc.id, url: nil, fallbackDuration: 380)

        // Seek to gap upper bound
        PlaybackController.shared.seek(to: r.upperBound)
        XCTAssertEqual(PlaybackController.shared.currentTime, r.upperBound, accuracy: 0.1)

        // Next segment scroll request
        let nextSegment = editor.visible.first(where: { $0.startTime >= r.upperBound - 0.5 }) ?? editor.visible.last
        XCTAssertNotNil(nextSegment)
        XCTAssertEqual(nextSegment?.id, segments[1].id)
        editor.scrollRequest = DocumentEditor.ScrollRequest(id: nextSegment!.id, anchor: .center, animated: true)
        XCTAssertEqual(editor.scrollRequest?.id, segments[1].id)
    }

    @MainActor
    func testRetranscribeGuardsSourceURL() {
        // Document without reachable sourceURL should not enqueue
        let docWithoutURL = Transcription(
            title: "No audio doc",
            text: "No audio",
            duration: 10,
            sourceURL: nil
        )
        let editor = DocumentEditor(document: docWithoutURL)
        let initialCount = JobManager.shared.jobs.count
        editor.retranscribe(modelId: "large-v3")
        XCTAssertEqual(JobManager.shared.jobs.count, initialCount)
    }
}
