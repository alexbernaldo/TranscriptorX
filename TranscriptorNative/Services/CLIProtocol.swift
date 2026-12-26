import Foundation

enum CLICommand: String, Codable {
    case transcribe, models, version, bench
    /// A tool of `tx mcp`.
    case history
}

struct CLIRequest: Codable {
    let command: CLICommand
    var paths: [String]
    var language: String?
    var format: String?
    var output: String?
    var outputDir: String?
    var overwrite: Bool?
    var model: String?
    var saveToHistory: Bool?
    /// `tx models --plain`: una línea «id<TAB>nombre» por modelo (formato de versiones anteriores).
    var plain: Bool?
    /// `tx bench --speakers`: also identifies speakers.
    var speakers: Bool?
    /// `history`: the tool and what it receives.
    var tool: String?
    var arguments: [String: String]?
}

enum CLIEventType: String, Codable {
    case accepted, partial, progress, completed, failed, models, version, bench, error, history
}

struct CLIServerEvent: Codable {
    let type: CLIEventType
    let jobId: UUID?
    let text: String?
    let percent: Int?
    let message: String?
    let payload: String?
}
