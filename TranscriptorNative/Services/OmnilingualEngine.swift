import CoreML
import Foundation

/// Local transcription of more than 1,600 languages with Omnilingual ASR, from Meta.
/// It writes letters as it hears them, without punctuation, so the sentences are cut at the pauses.
actor OmnilingualEngine {
    static let shared = OmnilingualEngine()
    static let modelId = "omnilingual-asr"
    /// A pause this long starts another segment.
    static let sentencePause: TimeInterval = 0.6

    /// The largest version needs macOS 15; the small one makes more mistakes and works on macOS 14.
    enum Version: CaseIterable {
        case large, small

        static var current: Version {
            if #available(macOS 15, *) { return .large }
            return .small
        }

        fileprivate var folder: String { self == .large ? "omnilingual-asr-1b" : "omnilingual-asr-300m" }
        fileprivate var model: String { self == .large ? "omnilingual-ctc-1b-fp16.mlmodelc" : "omnilingual-ctc-300m-int8.mlmodelc" }
        /// The large one never finishes compiling for the Neural Engine.
        fileprivate var computeUnits: MLComputeUnits { self == .large ? .cpuAndGPU : .cpuAndNeuralEngine }

        var remote: RemoteModel {
            switch self {
            case .large:
                return RemoteModel(
                    repository: "mahadegg/Omnilingual-ASR-CTC-1B-v2-CoreML-FP16-10s",
                    revision: "7edbdcda5f797669e847940f1fe222a4b9b26b39",
                    files: [
                        .init(path: "tokenizer.model", bytes: 91_481, sha256: OmnilingualEngine.vocabularyHash),
                        .init(path: "\(model)/analytics/coremldata.bin", bytes: 243,
                              sha256: "2a12f0b7eb8fef1b3bf116df49756b09097cced6c097236111fc24be5d494d46"),
                        .init(path: "\(model)/coremldata.bin", bytes: 444,
                              sha256: "6e1ae42c3e16eca2d5419df97082f7e6df62b33bda9ebc08ebc2a6acb6b87a24"),
                        .init(path: "\(model)/metadata.json", bytes: 2_005,
                              sha256: "71c9d059933e5cf9186f809c41dcd0eb41310a13eeae041bf3f7d9e4dbfde1f9"),
                        .init(path: "\(model)/model.mil", bytes: 515_417,
                              sha256: "e1e32553375f26062a28863ebe2cb1c5f094d573cffeb2fd00fb47691effa1ea"),
                        .init(path: "\(model)/weights/weight.bin", bytes: 1_951_401_504,
                              sha256: "b85a38589756000abf3aa3cf6d3155c14f3eb65b364af75576d4efa133d83c2c"),
                    ])
            case .small:
                return RemoteModel(
                    repository: "aufklarer/Omnilingual-ASR-CTC-300M-CoreML-INT8-10s",
                    revision: "ce99f14bbc768d8dc6ffd3235a21cd9751ceb139",
                    files: [
                        .init(path: "tokenizer.model", bytes: 91_481, sha256: OmnilingualEngine.vocabularyHash),
                        .init(path: "\(model)/analytics/coremldata.bin", bytes: 243,
                              sha256: "1c9abc8c44079a78529e89be1ec61d1f7b4f8a4d29c1c6e60a661944815796a4"),
                        .init(path: "\(model)/coremldata.bin", bytes: 373,
                              sha256: "8e7eef184a78f42925af7c9b3b3b1cea18bd7743eda9c036f0eda21f2ca95e18"),
                        .init(path: "\(model)/model.mil", bytes: 368_276,
                              sha256: "49db064ee1912d3a82059d43263cfeb7b1ac32a60c9346334035eca4036870bb"),
                        .init(path: "\(model)/weights/weight.bin", bytes: 326_444_192,
                              sha256: "158084272159ff8b0583846782beba8b5b118aa1255528b0a21d3a77c8061612"),
                    ])
            }
        }
    }

    private static let vocabularyHash = "8aa11a1092142ef472537476ef6e76541123e2f0d789b79f3ebd119008240b1e"

    private let version = Version.current
    private var loaded: OmnilingualModel?
    private var loading: Task<OmnilingualModel, Error>?

    private init() {
        Task { @MainActor in
            ModelMemoryManager.shared.registerUnloadHandler { [weak self] in
                await self?.cleanup(keeping: $0)
            }
        }
    }

    // MARK: - Files

    static func directory(for version: Version = .current) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Transcriptor/models/\(version.folder)", isDirectory: true)
    }

    static var isDownloaded: Bool { Version.current.remote.isComplete(in: directory()) }

    func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await version.remote.download(to: Self.directory(for: version), onProgress: progress)
        ModelStorageService.shared.notifyChanged()
    }

    private func loadModel() async throws -> OmnilingualModel {
        if let loaded { return loaded }
        guard Self.isDownloaded else { throw CohereEngine.CohereError.modelNotFound(Self.modelId) }
        // Someone else may be loading it already: the dictation shortcut and the warm-up, for example.
        if let loading { return try await loading.value }
        let folder = Self.directory(for: version)
        let task = Task { [version] in
            try OmnilingualModel(
                model: folder.appendingPathComponent(version.model),
                vocabulary: OmnilingualVocabulary(sentencePiece: Data(contentsOf: folder.appendingPathComponent("tokenizer.model"))),
                computeUnits: version.computeUnits)
        }
        loading = task
        defer { loading = nil }
        let model = try await task.value
        loaded = model
        return model
    }

    /// Loads the model and runs it once, so that the first real use does not wait.
    func prepare() async throws {
        guard loaded == nil else { return }
        _ = try await loadModel().hear([Float](repeating: 0, count: AudioLoader.speechSampleRate)[...], penalties: nil)
    }

    func cleanup(keeping modelId: String? = nil) {
        guard modelId != Self.modelId else { return }
        loaded = nil
    }

    // MARK: - Transcription

    func transcribe(
        _ audio: PreparedAudio,
        settings: TranscriptionSettings,
        onProgress: @escaping (Double) -> Void,
        onSegment: ((TranscriptionService.LiveSegment) -> Void)? = nil,
        onPhase: ((JobPhase) -> Void)? = nil
    ) async throws -> TranscriptionResult {
        onPhase?(.loadingModel)
        let model = try await loadModel()

        onPhase?(.transcribing)
        let samples = audio.samples
        let rate = Double(AudioLoader.speechSampleRate)
        let language = settings.language.isEmpty ? "auto" : settings.language
        let style = settings.transcriptStyle ?? .clean
        // The model is not told the language, but it can be kept from writing it with other letters.
        let penalties = model.vocabulary.penalties(script: SpokenLanguages.language(language)?.script)

        var words: [WordSentenceGrouping.TimedWord] = []
        for window in Self.windows(samples) {
            try Task.checkCancellation()
            onProgress(Double(window.lowerBound) / Double(samples.count))
            let new = Self.words(from: try model.hear(samples[window], penalties: penalties))
                .map { $0.shifted(by: Double(window.lowerBound) / rate) }
            words += new
            let written = TranscriptAssembler.segments(from: new, language: language, style: style, pause: Self.sentencePause)
            for segment in written {
                onSegment?(.init(startTime: segment.startTime, endTime: segment.endTime, text: segment.text))
            }
        }

        let (segments, unheard) = try await TranscriptAssembler.assemble(
            words, audio: audio, language: language, style: style, terms: settings.terms, pause: Self.sentencePause
        ) { piece in
            try Self.windows(piece).flatMap { window in
                Self.words(from: try model.hear(piece[window], penalties: penalties))
                    .map { $0.shifted(by: Double(window.lowerBound) / rate) }
            }
        }
        var result = TranscriptionResult(segments: segments, showTimestamps: true)
        result.unheardSpans = unheard
        return result
    }

    /// Pieces of ten seconds at most, cut at their quietest moment. The whole audio is heard: this model writes nothing
    /// in the silences, and the speech detector misses some quiet voices.
    static func windows(_ samples: [Float]) -> [Range<Int>] {
        SpeechBlockPlanner.blocks(samples, sampleRate: AudioLoader.speechSampleRate, maxSeconds: OmnilingualModel.windowSeconds)
            .filter { window in samples[window].contains { abs($0) > silence } }
    }

    /// Digital silence, or almost: louder, it would be heard as noise.
    private static let silence: Float = 0.001

    /// Joins the characters in words. A word is as sure as its least sure character.
    static func words(from heard: [OmnilingualModel.Heard]) -> [WordSentenceGrouping.TimedWord] {
        var words: [WordSentenceGrouping.TimedWord] = []
        var current: [OmnilingualModel.Heard] = []
        func close() {
            defer { current = [] }
            guard let first = current.first, let last = current.last else { return }
            words.append(.init(
                start: first.start, end: last.end, text: current.map(\.character).joined(),
                confidence: current.map(\.probability).min()))
        }
        for piece in heard {
            if piece.character.allSatisfy(\.isWhitespace) { close(); continue }
            if let last = current.last, startsWord(piece.character, after: last.character) { close() }
            current.append(piece)
        }
        close()
        return words
    }

    /// Chinese, Japanese and Thai have no spaces: each character is a word, with the marks that follow it.
    private static func startsWord(_ text: String, after previous: String) -> Bool {
        guard let first = text.first, let last = previous.last else { return false }
        let isMark = text.unicodeScalars.allSatisfy { $0.properties.generalCategory == .nonspacingMark || $0.properties.generalCategory == .spacingMark }
        guard !isMark, !first.isPunctuation else { return false }
        return WordSentenceGrouping.isCJKOrThaiOrFullWidth(first) || WordSentenceGrouping.isCJKOrThaiOrFullWidth(last)
    }
}
