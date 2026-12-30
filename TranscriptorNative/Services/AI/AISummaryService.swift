import Foundation

/// Title, summary and tags with the AI that the user chose.
@MainActor
final class AISummaryService: ObservableObject {
    static let shared = AISummaryService()

    enum Kind { case title, shortSummary, longSummary, tags }

    private nonisolated static let preferred = ["llama3.2", "qwen2.5", "phi3"]

    /// The one to start with: a known one if there is, and never one of the cloud.
    nonisolated static func firstChoice(of models: [OllamaModel]) -> OllamaModel? {
        let local = models.filter(\.place.isThisMac)
        return preferred.lazy.compactMap { name in local.first { $0.name == name || $0.name.hasPrefix(name + ":") } }.first
            ?? local.first { !$0.name.contains("/") } ?? local.first
    }

    /// Client for an explicit provider choice (inspector › IA). `model` is the provider's model name.
    func client(for provider: AIProviderKind, model: String?) async -> (any LocalLLMClient)? {
        switch provider {
        case .ollama:
            guard let models = await OllamaClient.models() else { return nil }
            if let model, !model.isEmpty {
                let chosen = models.first { $0.name == model } ?? OllamaModel(name: model, remoteHost: nil)
                return OllamaClient(model: model, place: chosen.place)
            }
            return Self.firstChoice(of: models).map { OllamaClient(model: $0.name, place: $0.place) }
        case .lmstudio:
            let c = LMStudioClient(model: model ?? "")
            return await c.isAvailable() ? c : nil
        case .appleFoundation:
            let c = AppleFoundationClient()
            return await c.isAvailable() ? c : nil
        case .qwen:
            let c = QwenClient()
            return await c.isAvailable() ? c : nil
        }
    }

    /// Models offered by a local server (Ollama `/api/tags`, LM Studio `/v1/models`).
    func availableModels(for provider: AIProviderKind) async -> [AIModel] {
        switch provider {
        case .ollama:
            return (await OllamaClient.models() ?? []).map { AIModel(name: $0.name, place: $0.place) }
        case .lmstudio:
            struct Models: Decodable { struct M: Decodable { let id: String }; let data: [M] }
            var req = URLRequest(url: URL(string: "http://localhost:1234/v1/models")!)
            req.timeoutInterval = 2
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let models = try? JSONDecoder().decode(Models.self, from: data) else { return [] }
            return models.data.map { AIModel(name: $0.id, place: .thisMac) }
        case .appleFoundation, .qwen:
            return []
        }
    }

    /// Runs a task and returns the text without writing to storage (the caller decides).
    func generate(_ kind: Kind, transcript: String, language: String, using client: any LocalLLMClient) async throws -> String {
        try await answer(kind, transcript: transcript, language: language, using: client).withoutEmoji
    }

    private func answer(_ kind: Kind, transcript: String, language: String, using client: any LocalLLMClient) async throws -> String {
        func ask(_ text: String) async throws -> String {
            let (task, request) = Self.prompt(for: kind, language: language)
            return try await client.ask(task, request: request, about: text, temperature: 0.2)
        }
        let limit = client.maximumText
        guard kind == .longSummary, transcript.count > limit else {
            return try await ask(String(transcript.prefix(limit)))
        }
        // Part by part, until what is left can be read at once.
        var text = transcript
        while text.count > limit {
            var partials: [String] = []
            for (index, part) in Self.parts(of: text, limit: limit).enumerated() {
                try Task.checkCancellation()
                let partial = try await ask(part)
                partials.append("Part \(index + 1): " + partial.prefix(limit / 4))
            }
            text = partials.joined(separator: "\n\n")
        }
        return try await ask(text)
    }

    /// Cut at a space, so no word is lost.
    nonisolated static func parts(of text: String, limit: Int) -> [String] {
        var parts: [String] = []
        var rest = Substring(text)
        while rest.count > limit {
            let piece = rest.prefix(limit)
            let end = piece.lastIndex(where: \.isWhitespace).flatMap { $0 > piece.startIndex ? $0 : nil } ?? piece.endIndex
            parts.append(String(rest[..<end]))
            rest = rest[end...].drop(while: \.isWhitespace)
        }
        return rest.isEmpty ? parts : parts + [String(rest)]
    }

    /// What the AI has to do, and how it is asked for. The language is said: a small AI answers in the one of the instructions.
    nonisolated static func prompt(for kind: Kind, language: String) -> (task: String, request: String) {
        let language = NotesWriter.name(of: language)
        switch kind {
        case .title:
            return ("You name transcripts in \(language). No quotes, colons, subtitles or emoji. Max 8 words.", "Title this transcript")
        case .shortSummary:
            return ("You summarize transcripts in \(language), in 20 words or fewer, one sentence, no preamble, no emoji.", "Summarize")
        case .longSummary:
            return ("""
                You write clear, structured summaries in \(language), with bullet points and section headings when useful. No emoji. \
                Use only what the transcript says. When something is corrected or settled later, write only the last version.
                """, "Summarize the following transcript concisely")
        case .tags:
            return ("You extract 3-6 single-word or short topic tags in \(language), comma separated, lowercase, no hashtags, no emoji.", "Tags for")
        }
    }
}

private extension String {
    /// Without emoji, and without the space that each one leaves.
    var withoutEmoji: String {
        split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let kept = line.filter { character in
                !character.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
            }
            guard kept.count != line.count else { return String(line) }
            return kept.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }
}
