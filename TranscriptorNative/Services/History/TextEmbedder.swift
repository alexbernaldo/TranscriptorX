@preconcurrency import CoreML
import Foundation

/// What a text means, as numbers: two texts about the same are close, even with other words or in another language.
/// EmbeddingGemma 2, by Google, on the Neural Engine. The packing follows FluidUse (Apache 2.0).
actor TextEmbedder {
    static let shared = TextEmbedder()

    enum Failure: Error { case damaged(String) }
    enum Use {
        case passage(title: String), question

        fileprivate func text(_ text: String) -> String {
            switch self {
            case .passage(let title): return "title: \(title.isEmpty ? "none" : title) | text: \(text)"
            case .question: return "task: search result | query: \(text)"
            }
        }
    }

    /// The first numbers say almost as much as all 768.
    static let size = 256
    /// Saved with each passage.
    static let model = "embeddinggemma-2/256"
    private static let hidden = 512
    private static let whole = 768
    private static let lengths = [64, 256, 512]

    private static let package = "EmbeddingGemma2Text.mlpackage"
    private static let remote = RemoteModel(
        repository: "FluidInference/embeddinggemma-2-coreml", revision: "3f978ddf92cac9aa07eb2dcf6eb36cf450f3dba4",
        files: [
            .init(path: "\(package)/Manifest.json", bytes: 617, sha256: nil),
            .init(path: "\(package)/Data/com.apple.CoreML/model.mlmodel", bytes: 7_323_423,
                  sha256: "0df9aca02807cf490db6d4f1c68607a8c7f486ad23b376d1968fd3be5eb14677"),
            .init(path: "\(package)/Data/com.apple.CoreML/weights/weight.bin", bytes: 276_815_424,
                  sha256: "75b97ab036ca87eae60560c4034a63d604201498dc4b6f6971dd0b1e4558d61f"),
            .init(path: "embeddings.bf16", bytes: 268_435_456, sha256: "56ebbdbfd706c827f3fae1d97aa39135c7ddc0f1e6d9b12f8565f84bbfbda877"),
            .init(path: "tokenizer.json", bytes: 32_170_510, sha256: "4d777ef5bdc1aa36227abdfb77c3e49e7b9c892d16e1b6bda41c393504828be4"),
        ])
    static var downloadSize: Int64 { remote.bytes }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Transcriptor/models/embeddinggemma-2")
    }
    private static var compiled: URL { folder.appendingPathComponent("EmbeddingGemma2Text.mlmodelc") }

    static var isSupported: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    static var isDownloaded: Bool {
        isSupported && FileManager.default.fileExists(atPath: compiled.path)
            && FileManager.default.fileExists(atPath: folder.appendingPathComponent("tokenizer.json").path)
    }

    static func delete() throws {
        try FileManager.default.removeItem(at: folder)
        ModelStorageService.shared.notifyChanged()
    }

    func download(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard !Self.isDownloaded else { return }
        try await Self.remote.download(to: Self.folder, onProgress: onProgress)
        let package = Self.folder.appendingPathComponent(Self.package)
        let result = try await MLModel.compileModel(at: package)
        try? FileManager.default.removeItem(at: Self.compiled)
        try FileManager.default.moveItem(at: result, to: Self.compiled)
        // The compiled one is all that is used.
        try? FileManager.default.removeItem(at: package)
        ModelStorageService.shared.notifyChanged()
        AppLogger.shared.log("Meaning search model ready", category: .model)
    }

    // MARK: - Embed

    private struct Loaded {
        let tokenizer: GemmaTokenizer
        let models: [Int: MLModel]
        let table: Data
    }
    private var loaded: Loaded?

    func unload() { loaded = nil }

    private func load() async throws -> Loaded {
        if let loaded { return loaded }
        guard #available(macOS 15, *) else { throw Failure.damaged("macOS") }
        var models: [Int: MLModel] = [:]
        for length in Self.lengths {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuAndNeuralEngine
            configuration.functionName = "embed_\(length)"
            models[length] = try await MLModel.load(contentsOf: Self.compiled, configuration: configuration)
        }
        let new = Loaded(
            tokenizer: try GemmaTokenizer(tokenizerJsonURL: Self.folder.appendingPathComponent("tokenizer.json")), models: models,
            table: try Data(contentsOf: Self.folder.appendingPathComponent("embeddings.bf16"), options: .alwaysMapped))
        loaded = new
        return new
    }

    /// A vector of length 1.
    func vector(of text: String, for use: Use) async throws -> [Float] {
        let model = try await load()
        let ids = model.tokenizer.encode(use.text(text), maxLength: 512)
        let length = Self.lengths.first { $0 >= ids.count } ?? 512
        let input = try MLMultiArray(shape: [1, length as NSNumber, Self.hidden as NSNumber], dataType: .float16)
        let mask = try MLMultiArray(shape: [1, length as NSNumber], dataType: .float16)
        let rows = input.dataPointer.assumingMemoryBound(to: Float16.self)
        let isWord = mask.dataPointer.assumingMemoryBound(to: Float16.self)
        let scale = Float(Self.hidden).squareRoot()
        let last = model.table.count / (Self.hidden * 2) - 1
        model.table.withUnsafeBytes { raw in
            let table = raw.bindMemory(to: UInt16.self)
            for position in 0..<length {
                let id = position < ids.count ? ids[position] : model.tokenizer.padId
                isWord[position] = position < ids.count ? 1 : 0
                let row = min(max(Int(id), 0), last) * Self.hidden
                for column in 0..<Self.hidden {
                    rows[position * Self.hidden + column] = Float16(Float(bitPattern: UInt32(table[row + column]) << 16) * scale)
                }
            }
        }
        let output = try await model.models[length]!.prediction(from: MLDictionaryFeatureProvider(dictionary: ["inputs_embeds": input, "attention_mask": mask]))
        guard let result = output.featureValue(for: "embedding")?.multiArrayValue, result.count == Self.whole else { throw Failure.damaged("embedding") }
        let vector = (0..<Self.size).map { result[$0].floatValue }
        let size = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard size > 0 else { throw Failure.damaged("embedding") }
        return vector.map { $0 / size }
    }
}
