import AppIntents
import Foundation

// MARK: - Entidad de modelo para Atajos

struct ModelAppEntity: AppEntity {
    static var defaultQuery = ModelAppEntityQuery()
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Transcription model")

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(id)")
    }
}

struct ModelAppEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ModelAppEntity] {
        // Un atajo guardado con un nombre (no un ID) se traduce al ID técnico.
        let ids = Set(identifiers.compactMap { ModelCatalog.migratedId(fromStored: $0) })
        return ModelCatalog.all
            .filter { ids.contains($0.id) }
            .map { ModelAppEntity(id: $0.id, name: $0.displayName) }
    }

    func suggestedEntities() async throws -> [ModelAppEntity] {
        ModelCatalog.visible(showExperimental: false).map {
            ModelAppEntity(id: $0.id, name: $0.displayName)
        }
    }
}

// MARK: - Intención: Transcribir archivo

/// Transcribe an audio/video file and return the plain text.
struct TranscribeFileIntent: AppIntent {
    static var title: LocalizedStringResource = "Transcribe file"
    static var description = IntentDescription("Transcribes an audio or video file with your current settings and returns the text.")

    @Parameter(title: "Audio or video file")
    var file: IntentFile

    @Parameter(title: "Transcription model")
    var model: ModelAppEntity?

    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let data = file.data
        guard !data.isEmpty else {
            throw $file.needsValueError("Pick an audio or video file.")
        }
        let ext = URL(fileURLWithPath: file.filename).pathExtension
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("intent_\(UUID().uuidString).\(ext.isEmpty ? "m4a" : ext)")
        try data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        guard FileInputService.isSupported(tmp) else {
            throw $file.needsValueError("Unsupported media type.")
        }

        var settings = TranscriptionSettings.default
        // Atajo con modelo concreto o «Automático» resuelto como un archivo más.
        settings.selectedModelId = model?.id ?? ModelSelection.autoToken
        settings = ModelSelection.prepare(settings, task: .files).settings
        let chosenModelId = settings.selectedModelId

        let result = try await TranscriptionService.shared.transcribe(
            file: tmp, modelId: chosenModelId, settings: settings,
            onProgress: { _ in })
        return .result(value: result.plainText)
    }
}

// MARK: - Intención: Obtener modelos disponibles

struct GetAvailableModelsIntent: AppIntent {
    static var title: LocalizedStringResource = "Get available models"
    static var description = IntentDescription("Returns the transcription models, with their name in the app and their technical ID.")

    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[ModelAppEntity]> {
        let entities = ModelCatalog.visible(showExperimental: false).map {
            ModelAppEntity(id: $0.id, name: $0.displayName)
        }
        return .result(value: entities)
    }
}

// MARK: - History

struct GetLastTranscriptionIntent: AppIntent {
    static var title: LocalizedStringResource = "Get last transcription"
    static var description = IntentDescription("Returns the last transcription of the history, with its notes, as Markdown.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let id = TranscriptionStorage.shared.loadItems().first?.id, let document = TranscriptionStorage.shared.find(id: id) else { return .result(value: "") }
        return .result(value: NotesDestination.file(for: document, withTranscript: true))
    }
}

struct SearchHistoryIntent: AppIntent {
    static var title: LocalizedStringResource = "Search in the history"
    static var description = IntentDescription("Returns the parts of your transcriptions that a question is about, with their title and time.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Question")
    var question: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await PassageSearch.shared.find(question).map(\.asText).joined(separator: "\n\n"))
    }
}
