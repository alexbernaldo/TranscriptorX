import Foundation

/// `tx mcp`: the history as tools of an agent, over the Model Context Protocol (JSON-RPC, a line for each message).
/// Every answer comes from the app, which has to be open and allow it.
private let tools: [[String: Any]] = [
    tool("search_transcriptions", "Searches all the transcriptions of the user by meaning and by words. Returns fragments with the id, title, date and time.",
         ["query": ["type": "string", "description": "What to look for, in any language"]], required: ["query"]),
    tool("read_transcription", "Returns a whole transcription as Markdown, with its notes and speakers.",
         ["id": ["type": "string", "description": "The id that the other tools return"]], required: ["id"]),
    tool("list_transcriptions", "Lists the last transcriptions: id, date, duration and title.",
         ["limit": ["type": "integer", "description": "How many, 20 by default and 200 at most"]], required: []),
]

private func tool(_ name: String, _ description: String, _ properties: [String: Any], required: [String]) -> [String: Any] {
    ["name": name, "description": description, "annotations": ["readOnlyHint": true, "openWorldHint": false],
     "inputSchema": ["type": "object", "properties": properties, "required": required]]
}

func serveMCP() -> Never {
    while let line = readLine(strippingNewline: true) {
        guard !line.isEmpty else { continue }
        guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
            reply(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
            continue
        }
        // A notification has no id and gets no answer.
        guard let id = message["id"], !(id is NSNull) else { continue }
        let params = message["params"] as? [String: Any] ?? [:]
        switch message["method"] as? String {
        case "initialize":
            reply(id, [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18", "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "transcriptor-x", "version": "5.0.0"],
            ])
        case "ping": reply(id, [:])
        case "tools/list": reply(id, ["tools": tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = (params["arguments"] as? [String: Any] ?? [:]).mapValues { "\($0)" }
            var text: String, isError = false
            do { text = try ask(name, arguments) } catch { (text, isError) = ((error as? ArgumentError)?.message ?? error.localizedDescription, true) }
            reply(id, ["content": [["type": "text", "text": text]], "isError": isError])
        default:
            reply(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]])
        }
    }
    exit(0)
}

private func reply(_ id: Any, _ result: [String: Any]) { reply(["jsonrpc": "2.0", "id": id, "result": result]) }

private func reply(_ message: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes) else { return }
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}

private func ask(_ tool: String, _ arguments: [String: String]) throws -> String {
    var request = CLIRequest(command: .history, paths: [])
    (request.tool, request.arguments) = (tool, arguments)
    let fd = try connect()
    defer { close(fd) }
    var data = try JSONEncoder().encode(request)
    data.append(0x0A)
    data.withUnsafeBytes { _ = write(fd, $0.baseAddress, data.count) }
    var answer = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
    while !answer.contains(0x0A) {
        let count = read(fd, &buffer, buffer.count)
        guard count > 0 else { break }
        answer.append(contentsOf: buffer[0..<count])
    }
    let event = try JSONDecoder().decode(CLIServerEvent.self, from: answer.prefix { $0 != 0x0A })
    guard event.type == .history else { throw ArgumentError(message: event.message ?? "Error") }
    return event.payload ?? ""
}
