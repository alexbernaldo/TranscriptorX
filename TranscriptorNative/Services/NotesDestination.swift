import Foundation

/// Where the notes go when a transcription is ready: a folder, as the one of Obsidian, or a shortcut of the user.
enum NotesDestination {
    static let folderKey = "notes.folder"
    static let savesKey = "notes.folder.automatic"
    static let transcriptKey = "notes.folder.transcript"
    static let shortcutKey = "notes.shortcut"

    static var folder: URL? { UserDefaults.standard.string(forKey: folderKey)?.nonEmpty.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    private static var saves: Bool { UserDefaults.standard.bool(forKey: savesKey) }
    private static var withTranscript: Bool { UserDefaults.standard.object(forKey: transcriptKey) as? Bool ?? true }
    private static var shortcut: String? { UserDefaults.standard.string(forKey: shortcutKey)?.trimmingCharacters(in: .whitespaces).nonEmpty }

    enum Failure: LocalizedError {
        case noFolder

        var errorDescription: String? { TXL.t("notes.folder.missing", "La carpeta de las notas ya no existe. Elígela en Ajustes › Exportar y conectar.") }
    }

    /// A Markdown file with properties that Obsidian and others can read.
    static func file(for document: Transcription, withTranscript: Bool) -> String {
        let speakers = Set((document.segments ?? []).filter { !$0.isDeleted }.compactMap(\.speaker)).sorted().compactMap { document.speakerNames?["\($0)"]?.nonEmpty }
        var properties = ["title: \(quoted(document.title))", "date: \(document.createdAt.isoDay)",
                          "duration: \(quoted(TXFormat.clock(document.duration)))"]
        if document.language != "auto" { properties.append("language: \(document.language)") }
        if !speakers.isEmpty { properties.append("speakers: [\(speakers.map(quoted).joined(separator: ", "))]") }
        let tags = (document.aiTags ?? []).map { $0.replacingOccurrences(of: " ", with: "-") }.filter { !$0.isEmpty }
        if !tags.isEmpty { properties.append("tags: [\(tags.map(quoted).joined(separator: ", "))]") }
        return "---\n\(properties.joined(separator: "\n"))\n---\n\n# \(document.title)\n\n" + NotesMarkdown.text(of: document, withTranscript: withTranscript)
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: " ") + "\""
    }

    /// Never over another file: the user may have written in it.
    static func save(_ document: Transcription, in folder: URL, withTranscript: Bool) throws -> URL {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw Failure.noFolder }
        let title = document.title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|#^[]").union(.newlines)).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .")).prefix(80)
        let name = "\(document.createdAt.isoDay) \(title.isEmpty ? "Transcriptor X" : String(title))"
        var file = folder.appendingPathComponent(name + ".md"), number = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appendingPathComponent("\(name) \(number).md")
            number += 1
        }
        try Data(Self.file(for: document, withTranscript: withTranscript).utf8).write(to: file, options: .withoutOverwriting)
        return file
    }

    /// «Guardar nota» in a document.
    static func save(_ document: Transcription) throws -> URL {
        guard let folder else { throw Failure.noFolder }
        return try save(document, in: folder, withTranscript: withTranscript)
    }

    /// When a transcription ends: what the user has turned on.
    @MainActor
    static func documentIsReady(_ document: Transcription) {
        do {
            if saves { _ = try save(document) }
        } catch {
            WorkspaceState.shared.post(BannerItem(
                key: "notes.folder", kind: .warning, title: TXL.t("notes.folder.failed", "No se pudo guardar la nota"), message: error.localizedDescription))
        }
        guard let shortcut else { return }
        Task {
            do {
                try await run(shortcut, with: document)
            } catch {
                WorkspaceState.shared.post(BannerItem(
                    key: "notes.shortcut", kind: .warning, title: TXL.f("notes.shortcut.failed", "El atajo «%@» no ha funcionado", shortcut), message: error.localizedDescription))
            }
        }
    }

    private struct ShortcutFailure: LocalizedError { var errorDescription: String? }

    private static func run(_ shortcut: String, with document: Transcription) async throws {
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        let file = try save(document, in: workspace.folder, withTranscript: withTranscript)
        let result = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/shortcuts"), ["run", shortcut, "--input-path", file.path])
        guard result.status == 0 else {
            throw ShortcutFailure(errorDescription: TXL.t("notes.shortcut.check", "Comprueba que existe en la app Atajos y que acepta un archivo."))
        }
    }
}
