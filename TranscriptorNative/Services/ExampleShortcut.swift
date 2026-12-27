import AppKit

/// Shortcuts ready to use: they receive the note of a transcription and send it to another app. They are made and signed on this Mac,
/// and Atajos asks for the address or the key when the user adds them, so this app never has them.
enum ExampleShortcut: String, CaseIterable, Identifiable {
    case slack, notion

    var id: String { rawValue }
    var app: String { self == .slack ? "Slack" : "Notion" }
    /// The one that it has in Atajos.
    var name: String { TXL.f("shortcut.example.name", "Transcripción a %@", app) }

    struct Failure: LocalizedError {
        var errorDescription: String? {
            TXL.t("shortcut.example.failed", "No se pudo crear el atajo. Comprueba que has iniciado sesión en iCloud en este Mac.")
        }
    }

    /// Opens Atajos with it, ready to be added.
    @MainActor
    func add() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("atajo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unsigned = folder.appendingPathComponent("sin-firmar.shortcut"), signed = folder.appendingPathComponent(name + ".shortcut")
        try PropertyListSerialization.data(fromPropertyList: workflow, format: .binary, options: 0).write(to: unsigned)
        let result = try await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/shortcuts"), ["sign", "--mode", "anyone", "--input", unsigned.path, "--output", signed.path])
        guard result.status == 0, FileManager.default.fileExists(atPath: signed.path) else { throw Failure() }
        NSWorkspace.shared.open(signed)
    }

    // MARK: - What it does

    var workflow: [String: Any] {
        let text = UUID().uuidString, clean = UUID().uuidString
        return [
            "WFWorkflowClientVersion": "2605.0.5", "WFWorkflowMinimumClientVersion": 900, "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowIcon": ["WFWorkflowIconStartColor": 4_274_264_319, "WFWorkflowIconGlyphNumber": 59_446],
            "WFWorkflowInputContentItemClasses": ["WFGenericFileContentItem", "WFStringContentItem"],
            "WFWorkflowOutputContentItemClasses": [String](), "WFWorkflowTypes": [String](), "WFWorkflowHasShortcutInputVariables": true,
            "WFWorkflowImportQuestions": [question],
            "WFWorkflowActions": [
                action("is.workflow.actions.detect.text", ["UUID": text, "WFInput": ["Value": ["Type": "ExtensionInput"], "WFSerializationType": "WFTextTokenAttachment"]]),
                // The properties of the file are for Obsidian.
                action("is.workflow.actions.text.replace", [
                    "UUID": clean, "WFInput": Self.output(of: text, named: "Text"), "WFReplaceTextFind": #"(?s)\A---\n.*?\n---\s*"#,
                    "WFReplaceTextReplace": "", "WFReplaceTextRegularExpression": true,
                ]),
                action("is.workflow.actions.downloadurl", request(with: Self.output(of: clean, named: "Updated Text"))),
            ],
        ]
    }

    private var question: [String: Any] {
        switch self {
        case .slack:
            return ["ActionIndex": 2, "Category": "Parameter", "ParameterKey": "WFURL", "DefaultValue": "",
                    "Text": TXL.t("shortcut.example.slack.ask", "Pega la dirección del webhook de tu canal de Slack (empieza por https://hooks.slack.com/)")]
        case .notion:
            return ["ActionIndex": 2, "Category": "Parameter", "ParameterKey": "WFHTTPHeaders", "DefaultValue": headers(key: "ntn_"),
                    "Text": TXL.t("shortcut.example.notion.ask", "Escribe tu clave de Notion detrás de «Bearer»")]
        }
    }

    private func request(with text: [String: Any]) -> [String: Any] {
        var parameters: [String: Any] = ["UUID": UUID().uuidString, "WFHTTPMethod": "POST", "WFHTTPBodyType": "JSON"]
        switch self {
        case .slack:
            parameters["WFURL"] = ""
            parameters["WFJSONValues"] = Self.dictionary([("text", text)])
        case .notion:
            parameters["WFURL"] = "https://api.notion.com/v1/pages"
            parameters["ShowHeaders"] = true
            parameters["WFHTTPHeaders"] = headers(key: "")
            // The heading of the note is the title of the page.
            parameters["WFJSONValues"] = Self.dictionary([("markdown", text), ("markdown_version", Self.plain("v2"))])
        }
        return parameters
    }

    private func headers(key: String) -> [String: Any] {
        Self.dictionary([("Authorization", Self.plain("Bearer " + key)), ("Notion-Version", Self.plain("2026-03-11"))])
    }

    private func action(_ identifier: String, _ parameters: [String: Any]) -> [String: Any] {
        ["WFWorkflowActionIdentifier": identifier, "WFWorkflowActionParameters": parameters]
    }

    private static func plain(_ text: String) -> [String: Any] { ["Value": ["string": text], "WFSerializationType": "WFTextTokenString"] }

    private static func output(of action: String, named name: String) -> [String: Any] {
        ["Value": ["string": "\u{FFFC}", "attachmentsByRange": ["{0, 1}": ["Type": "ActionOutput", "OutputName": name, "OutputUUID": action]]],
         "WFSerializationType": "WFTextTokenString"]
    }

    private static func dictionary(_ items: [(String, [String: Any])]) -> [String: Any] {
        ["Value": ["WFDictionaryFieldValueItems": items.map { ["WFItemType": 0, "WFKey": plain($0.0), "WFValue": $0.1] }], "WFSerializationType": "WFDictionaryFieldValue"]
    }
}
