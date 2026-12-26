import AVFoundation
import FluidAudio
import XCTest
@testable import TranscriptorNative

final class CohereEngineTests: XCTestCase {
    func testModelIdsMapToTheirCheckpoint() {
        XCTAssertEqual(CohereEngine.model(for: "cohere-transcribe-2.0-nano"), .transcribe2Nano)
        XCTAssertEqual(CohereEngine.model(for: "cohere-transcribe-2.0"), .transcribe2)
        XCTAssertNil(CohereEngine.model(for: "parakeet-tdt-0.6b-v3"))
        XCTAssertTrue(CohereEngine.directory(for: .transcribe2Nano).path.hasSuffix("FluidAudio/Models/cohere-transcribe-2.0-nano/q8"))
    }

    func testStyleMapsToTheModelMode() {
        XCTAssertEqual(TranscriptStyle.clean.cohereMode, .clean)
        XCTAssertEqual(TranscriptStyle.literal.cohereMode, .verbatim)
    }

    func testCatalogLanguagesMatchTheEngine() {
        XCTAssertEqual(ModelCatalog.languagesCohere, Set(CohereAsrConfig.Language.allCases.map(\.rawValue)))
    }

    func testDetectsLanguage() {
        XCTAssertEqual(CohereEngine.detectLanguage(of: "Buenos días, hoy vamos a hablar de la reunión."), .spanish)
        XCTAssertEqual(CohereEngine.detectLanguage(of: "今天我们讨论一下会议的内容。"), .chinese)
    }

    func testWordsKeepTimesButNotTheAlignerConfidence() {
        let words = CohereEngine.words(from: result("Hola a.", words: [("Hola", 0.2, 0.5), ("a.", 0.5, 0.6)]), duration: 10)
            .map { $0.shifted(by: 300) }
        XCTAssertEqual(words.map(\.text), ["Hola", "a."])
        XCTAssertEqual(words[0].start, 300.2, accuracy: 0.001)
        XCTAssertNil(words[1].confidence)
    }

    func testTextWithoutWordTimesIsKept() {
        XCTAssertEqual(CohereEngine.words(from: result("Hola.", words: []), duration: 10), [.init(start: 0, end: 10, text: "Hola.")])
        XCTAssertTrue(CohereEngine.words(from: result(" ", words: []), duration: 10).isEmpty)
    }

    func testSettingsSavedBeforeTheStyleExistedStillDecode() throws {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(TranscriptionSettings.default)) as? [String: Any])
        json["transcriptStyle"] = nil
        let decoded = try JSONDecoder().decode(TranscriptionSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.transcriptStyle)
    }

    private func result(_ text: String, words: [(String, Double, Double)]) -> CoherePipeline.TranscriptionResult {
        .init(text: text, tokenIds: [], encoderSeconds: 0, decoderSeconds: 0, totalSeconds: 0, cappedWindows: 0,
              wordTimings: words.map { WordTiming(word: $0.0, startTime: $0.1, endTime: $0.2) },
              tokenTimings: words.map { TokenTiming(token: $0.0, tokenId: -1, startTime: $0.1, endTime: $0.2, confidence: 0.5) })
    }
}

final class AudioLoaderTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("loader_\(UUID().uuidString).wav")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: url) }

    func testStereo48kHzBecomesMono16kHz() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000))
        buffer.frameLength = 96_000
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        XCTAssertTrue(AudioLoader.canDecode(url))
        XCTAssertEqual(Double(try AudioLoader.samples(from: url).count) / 16_000, 2, accuracy: 0.02)
    }

    func testRejectsWhatIsNotAudio() throws {
        try Data("not audio".utf8).write(to: url)
        XCTAssertFalse(AudioLoader.canDecode(url))
    }
}

final class SpeechBlockPlannerTests: XCTestCase {
    private let rate = 1_000

    func testShortAudioIsOneBlock() {
        XCTAssertEqual(blocks([Float](repeating: 1, count: 5 * rate)), [0..<(5 * rate)])
        XCTAssertTrue(blocks([]).isEmpty)
    }

    func testCutsInsideTheSilence() {
        var samples = [Float](repeating: 1, count: 100 * rate)
        for index in (50 * rate)..<(51 * rate) { samples[index] = 0 }
        let first = blocks(samples)[0]
        XCTAssertTrue((50 * rate..<51 * rate).contains(first.upperBound))
    }

    func testBlocksCoverEverythingWithinTheLimit() {
        let result = blocks([Float](repeating: 1, count: 333 * rate))
        XCTAssertEqual(result.first?.lowerBound, 0)
        XCTAssertEqual(result.last?.upperBound, 333 * rate)
        for (left, right) in zip(result, result.dropFirst()) { XCTAssertEqual(left.upperBound, right.lowerBound) }
        XCTAssertTrue(result.allSatisfy { !$0.isEmpty && $0.count <= 60 * rate })
    }

    private func blocks(_ samples: [Float]) -> [Range<Int>] {
        SpeechBlockPlanner.blocks(samples, sampleRate: rate, maxSeconds: 60)
    }

    /// Real windows of a recording that wrote their shared words twice.
    func testTheWordsOfTwoWindowsAreWrittenOnce() {
        func text(_ words: [(Double, Double, String)]) -> String {
            CohereEngine.withoutRepeats(words.map { .init(start: $0.0, end: $0.1, text: $0.2) }).map(\.text).joined(separator: " ")
        }
        XCTAssertEqual(text([(453.29, 453.57, "nuevo."), (458.28, 458.43, "Se"), (458.43, 459.04, "consideran"),
                             (458.29, 458.43, "Se"), (458.43, 459.04, "consideran"), (459.04, 459.50, "metales")]), "nuevo. Se consideran metales")
        XCTAssertEqual(text([(1134.25, 1135.96, "802.11a,"), (1136.55, 1138.55, "802.11b"), (1138.73, 1138.85, "y"), (1138.85, 1139.40, "802."),
                             (1134.40, 1135.96, "802-11A,"), (1136.55, 1138.55, "802-11B"), (1138.72, 1138.85, "y"), (1138.85, 1140.10, "802-11G")]),
                       "802.11a, 802.11b y 802-11G")
        XCTAssertEqual(text([(2938.37, 2938.64, "entre"), (2938.64, 2939.05, "tantos"), (2939.05, 2939.47, "otros."),
                             (2938.64, 2939.05, "Tantos"), (2939.06, 2939.48, "otros."), (2943.49, 2943.82, "Tienen")]), "entre tantos otros. Tienen")
        XCTAssertEqual(text([(0, 0.4, "uno"), (0.3, 0.35, "y"), (0.35, 0.8, "dos")]), "uno y dos", "times that touch are not a repeat")
    }
}

/// Runs a real engine: `TEST_RUNNER_TX_AUDIO=/path/audio.wav xcodebuild test …`, with the model downloaded.
final class EngineEndToEndTests: XCTestCase {
    func testTranscribesAFile() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["TX_AUDIO"] else { throw XCTSkip("needs TX_AUDIO") }
        let modelId = environment["TX_MODEL"] ?? CohereEngine.nanoId
        var settings = TranscriptionSettings.default
        settings.language = environment["TX_LANGUAGE"] ?? "auto"
        settings.transcriptStyle = environment["TX_STYLE"].flatMap(TranscriptStyle.init(rawValue:))
        if let words = environment["TX_WORDS"] {
            // Registered defaults last only this run.
            UserDefaults.standard.register(defaults: ["dictation.customWords": words.components(separatedBy: ",")])
        }
        settings.context = environment["TX_CONTEXT"]
        if environment["TX_VAD"] == "0" { settings.useVAD = false }
        if let beams = environment["TX_BEAMS"].flatMap(Int.init) { settings.beamSize = beams }
        settings.translate = environment["TX_TRANSLATE"] == "1"
        settings.useCoreML = environment["TX_COREML"] == "1"
        settings.suppressNonSpeech = environment["TX_SYMBOLS"] != "1"
        settings.enableDiarization = environment["TX_SPEAKERS"] == "1"
        settings.deepfilter = environment["TX_FILTERS"]?.contains("noise") ?? false
        settings.isolateVoice = environment["TX_FILTERS"]?.contains("voice") ?? false
        settings.normalize = environment["TX_FILTERS"]?.contains("volume") ?? false
        let meter = MemoryMeter()
        await meter.start()
        PipelinePolicy.override = environment["TX_OVERLAP"].map { $0 == "1" }
        defer { PipelinePolicy.override = nil }
        let clock = PhaseClock()
        let start = Date()
        let result = try await TranscriptionService.shared.transcribe(
            file: URL(fileURLWithPath: path), modelId: modelId, settings: settings, onProgress: { _ in },
            onPhase: { clock.enter($0.measurementName) })
        let seconds = Date().timeIntervalSince(start)
        let peak = await meter.stop()
        XCTAssertFalse(result.segments.isEmpty)
        XCTAssertTrue(zip(result.segments, result.segments.dropFirst()).allSatisfy { $0.startTime <= $1.startTime })

        let words = result.segments.flatMap { $0.words ?? [] }
        let confidences = words.compactMap(\.confidence)
        let shares = [0.5, 0.6, 0.7, 0.75].map { limit in
            "\(limit): " + String(format: "%.1f%%", 100 * Double(confidences.filter { Double($0) < limit }.count) / Double(words.count))
        }
        let report = """
            \(modelId) \(settings.transcriptStyle?.rawValue ?? "default")
            seconds=\(seconds) peakMB=\(Int(peak)) segments=\(result.segments.count) words=\(words.count) \
            fillers=\(BenchTextMetrics.fillerCount(in: result.plainText, language: settings.language))
            phases=\(clock.finish().mapValues { ($0 * 10).rounded() / 10 }) speakers=\(Set(result.segments.compactMap(\.speaker)).count)
            doubtful=\(shares)
            filters failed=\(result.failedFilters.map(\.rawValue)) me=\(result.speakerNames?.first { $0.value == TXL.t("speakers.me", "Yo") }?.key ?? "none")
            unheard=\((result.unheardSpans ?? []).map { String(format: "%.1f-%.1f", $0.start, $0.end) })
            \(result.plainText)

            """
        if let output = environment["TX_OUTPUT"] {
            try report.write(toFile: output, atomically: true, encoding: .utf8)
            let rows = result.segments.flatMap { segment in
                (segment.words ?? []).map { String(format: "%.2f\t%d\t%@\t%.2f", $0.start, segment.speaker ?? -1, $0.text, $0.end) }
            }
            try rows.joined(separator: "\n").write(toFile: output + ".words.tsv", atomically: true, encoding: .utf8)
        }
    }

    /// Dictations after a rest in the background: `TX_DICTATIONS=<folder> TX_IDLE=<seconds>`.
    @MainActor
    func testDictationsAreFastAfterARest() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["TX_DICTATIONS"] else { throw XCTSkip("needs TX_DICTATIONS") }
        let modelId = environment["TX_MODEL"] ?? ModelEngineSettings.fastModelId
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" }.sorted { $0.path < $1.path }
        let manager = ModelMemoryManager.shared
        manager.setPinned(modelId)
        let before = MemoryMeter.currentFootprintMB()
        let loading = Date()
        await DictationReadiness.shared.prepare(modelId)
        var report = "\(modelId) load=\(Date().timeIntervalSince(loading)) s memory=\(MemoryMeter.currentFootprintMB() - before) MB\n"
        manager.handleWillResignActive()
        try await Task.sleep(for: .seconds(Double(environment["TX_IDLE"] ?? "0") ?? 0))
        report += "after the rest: active=\(manager.activeModelId ?? "none")\n"
        var settings = TranscriptionSettings.default
        settings.language = "auto"
        var times: [Double] = []
        for file in files {
            let start = Date()
            let result = try await TranscriptionService.shared.transcribe(
                file: file, modelId: modelId, settings: settings, onProgress: { _ in })
            let text = DictationText.clean(result.plainText, language: "es", removeFillers: true)
            times.append(Date().timeIntervalSince(start))
            report += String(format: "%.0f ms  %@\n", times.last! * 1000, text)
            // What the dictation cleaning still changes after the engine's own.
            if text != result.plainText.trimmingCharacters(in: .whitespacesAndNewlines) { report += "    before cleaning: \(result.plainText)\n" }
        }
        let sorted = times.sorted()
        report += String(format: "first=%.0f median=%.0f worst=%.0f ms\n", times[0] * 1000, sorted[sorted.count / 2] * 1000, sorted.last! * 1000)
        if let output = environment["TX_OUTPUT"] { try report.write(toFile: output, atomically: true, encoding: .utf8) }
    }
}
