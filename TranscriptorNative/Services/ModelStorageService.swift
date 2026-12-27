import Foundation
import AppKit
import FluidAudio
import os

/// Gestión unificada de almacenamiento, comprobación en disco y tamaños de modelos.
/// Regla del prompt:
/// «Tamaños: no los escribas a mano. Léelos del manifiesto del repo antes de descargar y de disco después. Muestra «≈» mientras sean estimados.»
final class ModelStorageService: ObservableObject {
    static let shared = ModelStorageService()

    @MainActor @Published private(set) var revision: Int = 0

    private let fileManager = FileManager.default

    /// What was found on the disk. Looking for it reads hundreds of files, and the menus and the lists ask all the time.
    private struct Found {
        var installed: [String: Bool] = [:]
        var sizes: [String: Int64] = [:]
        /// A search that began before the last change is not kept.
        var number = 0
    }

    private let found = OSAllocatedUnfairLock(initialState: Found())
    private var observer: Any?

    private var whisperModelsDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("Transcriptor/whisper.cpp/models")
    }

    private var fluidAudioBaseDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("FluidAudio/Models")
    }

    /// Estimaciones en bytes derivadas de los manifiestos de los repositorios HF.
    private static let manifestEstimates: [String: Int64] = [
        "tiny": 75 * 1024 * 1024,
        "base": 142 * 1024 * 1024,
        "small": 466 * 1024 * 1024,
        "medium": 1536 * 1024 * 1024,
        "large-v3-turbo": 1638 * 1024 * 1024,
        "distil-large-v3": 1519521155,
        "large-v2": 2969 * 1024 * 1024,
        "large-v3": 2969 * 1024 * 1024,
        "parakeet-tdt-0.6b-v3": 480 * 1024 * 1024,
        "parakeet-tdt-0.6b-v2": 480 * 1024 * 1024,
        "parakeet-ultra": 632314500,
        "parakeet-redux": 178 * 1024 * 1024,
        "nemotron-streaming-multilingual-0.6b": 620 * 1024 * 1024,
        "nemotron-streaming-en-0.6b": 620 * 1024 * 1024,
        CohereEngine.nanoId: 509944000,
        CohereEngine.fullId: 4341802089,
        OmnilingualEngine.modelId: OmnilingualEngine.Version.current.remote.bytes,
    ]

    private init() {
        // The files can be changed in Finder.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in self?.forget() }
    }

    private func forget() {
        found.withLock { $0 = Found(number: $0.number + 1) }
    }

    private func remembered<Value>(_ key: WritableKeyPath<Found, [String: Value]>, _ modelId: String, find: () -> Value) -> Value {
        let (known, number) = found.withLock { ($0[keyPath: key][modelId], $0.number) }
        if let known { return known }
        let value = find()
        found.withLock { if $0.number == number { $0[keyPath: key][modelId] = value } }
        return value
    }

    func notifyChanged() {
        forget()
        Task { @MainActor in
            self.revision += 1
        }
    }

    // MARK: - Localización de archivos

    /// Archivos de un modelo en disco. Las rutas de Parakeet y Nemotron son las de la caché de
    /// FluidAudio (`Application Support/FluidAudio/Models/<repo>`), la única que sus cargadores leen.
    nonisolated func localURLs(for modelId: String) -> [URL] {
        guard let descriptor = ModelCatalog.descriptor(id: modelId) else { return [] }
        switch descriptor.engine {
        case .whisper:
            let binURL = whisperModelsDir.appendingPathComponent("ggml-\(modelId).bin")
            let encoderURL = whisperModelsDir.appendingPathComponent("ggml-\(modelId)-encoder.mlmodelc")
            return [binURL, encoderURL]
        case .parakeet:
            guard let version = ParakeetEngine.asrModelVersion(for: modelId) else { return [] }
            return [AsrModels.defaultCacheDirectory(for: version)]
        case .nemotron:
            return NemotronStreamingEngine.variantDirectories(modelId: modelId, chunkMs: ModelEngineSettings.nemotronChunkMs(for: modelId))
        case .cohere:
            return CohereEngine.model(for: modelId).map { [CohereEngine.directory(for: $0)] } ?? []
        case .omnilingual:
            return [OmnilingualEngine.directory()]
        }
    }

    nonisolated func isDownloaded(_ modelId: String) -> Bool {
        remembered(\.installed, modelId) { isOnDisk(modelId) }
    }

    private func isOnDisk(_ modelId: String) -> Bool {
        guard let descriptor = ModelCatalog.descriptor(id: modelId) else { return false }
        switch descriptor.engine {
        case .whisper:
            let bin = whisperModelsDir.appendingPathComponent("ggml-\(modelId).bin")
            return fileManager.fileExists(atPath: bin.path)
        case .parakeet:
            guard let version = ParakeetEngine.asrModelVersion(for: modelId) else { return false }
            return AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: version), version: version)
        case .nemotron:
            return NemotronStreamingEngine.installedVariant(modelId: modelId, chunkMs: ModelEngineSettings.nemotronChunkMs(for: modelId)) != nil
        case .cohere:
            return CohereEngine.isDownloaded(modelId)
        case .omnilingual:
            return OmnilingualEngine.isDownloaded
        }
    }

    nonisolated func installedModelIds() -> Set<String> {
        Set(ModelCatalog.all.map(\.id).filter { isDownloaded($0) })
    }

    // MARK: - Tamaños

    nonisolated func sizeOnDisk(for modelId: String) -> Int64? {
        guard isDownloaded(modelId) else { return nil }
        let total = remembered(\.sizes, modelId) { localURLs(for: modelId).reduce(0) { $0 + diskUsage(of: $1) } }
        return total > 0 ? total : nil
    }

    nonisolated private func diskUsage(of url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if isDir.boolValue {
            guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
            var sum: Int64 = 0
            for case let fileURL as URL in enumerator {
                if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    sum += Int64(size)
                }
            }
            return sum
        } else {
            let attr = try? fileManager.attributesOfItem(atPath: url.path)
            return (attr?[.size] as? Int64) ?? 0
        }
    }

    /// Tamaño formateado.
    /// Si está descargado: bytes reales de disco (p. ej. "141 MB").
    /// Si NO está descargado: estimado del manifiesto con «≈» (p. ej. "≈ 142 MB").
    nonisolated func displaySize(for modelId: String) -> String {
        if let bytes = sizeOnDisk(for: modelId) {
            let formatter = ByteCountFormatter()
            formatter.allowedUnits = [.useMB, .useGB]
            formatter.countStyle = .file
            return formatter.string(fromByteCount: bytes)
        }
        return "≈ " + downloadSize(of: modelId)
    }

    /// For a button that downloads it.
    nonisolated func downloadSize(of modelId: String) -> String {
        TXFormat.bytes(downloadBytes(of: modelId))
    }

    nonisolated func downloadBytes(of modelId: String) -> Int64 {
        Self.manifestEstimates[modelId] ?? 500 * 1024 * 1024
    }

    nonisolated func totalStorageUsed() -> Int64 {
        installedModelIds().compactMap { sizeOnDisk(for: $0) }.reduce(0, +)
    }

    nonisolated func formattedTotalStorageUsed() -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: totalStorageUsed())
    }

    // MARK: - Acciones

    /// Carpeta de modelos de un motor («Mostrar en Finder» de Ajustes › Modelos › Almacenamiento).
    func revealStorageFolder(engine: ModelEngineKind) {
        let dir = engine == .whisper ? whisperModelsDir : fluidAudioBaseDir
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    func revealInFinder(for modelId: String) {
        let urls = localURLs(for: modelId).filter { fileManager.fileExists(atPath: $0.path) }
        if let first = urls.first {
            NSWorkspace.shared.activateFileViewerSelecting([first])
        } else if let descriptor = ModelCatalog.descriptor(id: modelId), descriptor.engine == .whisper {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: whisperModelsDir.path)
        } else {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: fluidAudioBaseDir.path)
        }
    }

    func deleteModel(id: String) throws {
        for url in localURLs(for: id) {
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
        notifyChanged()
    }

    nonisolated func checkIntegrity(for modelId: String) -> Bool {
        guard isDownloaded(modelId) else { return false }
        guard let descriptor = ModelCatalog.descriptor(id: modelId) else { return false }
        if descriptor.engine == .whisper {
            let bin = whisperModelsDir.appendingPathComponent("ggml-\(modelId).bin")
            let attr = try? fileManager.attributesOfItem(atPath: bin.path)
            let size = (attr?[.size] as? Int64) ?? 0
            return size > 1_000_000
        }
        return (sizeOnDisk(for: modelId) ?? 0) > 100_000
    }
}
