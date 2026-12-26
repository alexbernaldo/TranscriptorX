import Foundation

/// What an agent can read of the history. There is no tool that writes.
enum HistoryTools {
    static let isOnKey = "mcp.enabled"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: isOnKey) }

    struct Failure: LocalizedError { let errorDescription: String? }

    static func run(_ tool: String, _ arguments: [String: String], storage: TranscriptionStorage = .shared, search: PassageSearch = .shared) async throws -> String {
        switch tool {
        case "list_transcriptions":
            let limit = min(max(arguments["limit"].flatMap(Int.init) ?? 20, 1), 200)
            return storage.loadItems().prefix(limit).map { item in
                "\(item.id.uuidString)\t\(item.createdAt.isoDay)\t\(TXFormat.clock(item.duration))\t\(item.title)"
            }.joined(separator: "\n").nonEmpty ?? "The history is empty."
        case "search_transcriptions":
            guard let query = arguments["query"]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty else { throw Failure(errorDescription: "Missing argument: query") }
            let found = try await search.find(query, count: 8)
            return found.map { "id: \($0.passage.document.uuidString)\n\($0.asText)" }.joined(separator: "\n\n").nonEmpty ?? "Nothing found."
        case "read_transcription":
            guard let id = arguments["id"].flatMap(UUID.init(uuidString:)), storage.loadItems().contains(where: { $0.id == id }), let document = storage.find(id: id) else {
                throw Failure(errorDescription: "There is no transcription with that id.")
            }
            return NotesDestination.file(for: document, withTranscript: true)
        default:
            throw Failure(errorDescription: "Unknown tool: \(tool)")
        }
    }
}
