import Foundation

/// Runs the downloaded AI in another program, Kapitsa: if it fails, the app goes on, and its memory comes back when it closes.
/// Only this Mac can reach it, with a key that changes each time and that no other app sees.
actor QwenServer {
    static let shared = QwenServer(
        program: Bundle.main.resourceURL?.appendingPathComponent("kapitsa"), model: QwenModel.directory, home: QwenModel.workFolder)

    enum Failure: LocalizedError, Equatable {
        case missingProgram, didNotStart, stopped, textTooLong, refused(Int)

        var errorDescription: String? {
            switch self {
            case .missingProgram, .didNotStart: return TXL.f("ai.qwen.didNotStart", "%@ no ha podido arrancar. Vuelve a intentarlo.", QwenModel.name)
            case .stopped: return TXL.f("ai.qwen.stopped", "%@ se ha cerrado antes de terminar. Vuelve a intentarlo.", QwenModel.name)
            case .textTooLong: return TXL.f("ai.qwen.tooLong", "El texto es demasiado largo para %@", QwenModel.name)
            case .refused(let status): return TXL.f("ai.qwen.refused", "%@ no ha podido contestar (código %d)", QwenModel.name, status)
            }
        }
    }

    private struct Running {
        let process: Process
        let port: UInt16
        let key: String

        func request(_ path: String) -> URLRequest {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            return request
        }
    }

    /// More than the longest text needs in any language. It takes no more memory until it is used.
    private static let context = 65_536
    private static let longestAnswer = 3_000
    private static let startPatience: Duration = .seconds(60)
    /// If the app is killed, nobody closes the program: it frees its memory by itself after these minutes.
    private static let forgottenMinutes = 5

    private let program: URL?
    private let model: URL
    private let home: URL
    private let session: URLSession
    private var running: Running?
    private var starting: Task<Running, Error>?

    init(program: URL?, model: URL, home: URL) {
        (self.program, self.model, self.home) = (program, model, home)
        let configuration = URLSessionConfiguration.ephemeral
        // It answers when it has finished, and a long text takes a while.
        configuration.timeoutIntervalForRequest = 600
        configuration.connectionProxyDictionary = [:]
        session = URLSession(configuration: configuration)
    }

    var processIdentifier: Int32? {
        guard let running, running.process.isRunning else { return nil }
        return running.process.processIdentifier
    }

    func open() async throws { _ = try await ready() }

    /// Cancelling the task stops the model at once.
    func answer(system: String, user: String, temperature: Double) async throws -> String {
        let server = try await ready()
        var request = server.request("/v1/chat/completions")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            "temperature": temperature, "max_tokens": Self.longestAnswer,
            "chat_template_kwargs": ["enable_thinking": false],
        ] as [String: Any])
        do {
            let (data, response) = try await session.data(for: request)
            return try Self.text(of: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
            AppLogger.shared.logError(error, context: "Qwen", category: .model)
            stop()
            throw Failure.stopped
        }
    }

    static func text(of data: Data, status: Int) throws -> String {
        struct Answer: Decodable {
            struct Message: Decodable { let content: String? }
            struct Choice: Decodable { let message: Message }
            struct Problem: Decodable { let code: String? }
            let choices: [Choice]?
            let error: Problem?
        }
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        guard status == 200 else {
            throw answer?.error?.code == "context_length_exceeded" ? Failure.textTooLong : Failure.refused(status)
        }
        let text = answer?.choices?.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { throw AIError.emptyResponse }
        return text
    }

    // MARK: - The program

    private func ready() async throws -> Running {
        if let running, running.process.isRunning { return running }
        running = nil
        // Two tasks can ask for it at once.
        if let starting { return try await starting.value }
        let task = Task { try await start() }
        starting = task
        defer { starting = nil }
        let server = try await task.value
        running = server
        return server
    }

    private func start() async throws -> Running {
        guard let program, FileManager.default.isExecutableFile(atPath: program.path) else { throw Failure.missingProgram }
        closeForgotten()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let begin = Date()
        let server = Running(process: Process(), port: try Self.freePort(), key: Self.newKey())
        let settings = Pipe()
        server.process.executableURL = program
        server.process.arguments = ["serve", "--config", "-"]
        server.process.environment = [
            "HOME": home.path, "PATH": "/usr/bin:/bin",
            "KAPITSA_HOME": home.path, "KAPITSA_NO_AUTO_UPDATE": "1", "KAPITSA_NO_PROMPT": "1",
        ]
        server.process.standardInput = settings
        server.process.standardOutput = FileHandle.nullDevice
        server.process.standardError = FileHandle.nullDevice
        try server.process.run()
        try? Data("\(server.process.processIdentifier)".utf8).write(to: Self.record(in: home))
        // The key goes here because every app can read the arguments of a program.
        try settings.fileHandleForWriting.write(contentsOf: Self.settings(model: model, port: server.port, key: server.key))
        try settings.fileHandleForWriting.close()
        do {
            try await waitUntilReady(server)
        } catch {
            server.process.terminate()
            throw error
        }
        AppLogger.shared.log("Qwen ready in \(Int(Date().timeIntervalSince(begin) * 1000)) ms", category: .model)
        return server
    }

    static func settings(model: URL, port: UInt16, key: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            // Only this Mac, and nothing about it is announced in the network.
            "model": model.path, "private": true, "local": true, "port": Int(port), "api_key": key,
            "context": context, "slots": 1,
            // It guesses words with a part of the model, which takes less memory than another one, and reads also with the Neural Engine.
            "dflash": "none", "profile": "fast",
            // Nothing of what it reads is written on the disk.
            "disk_cache": "0", "idle_unload": forgottenMinutes,
        ] as [String: Any])
    }

    private func waitUntilReady(_ server: Running) async throws {
        let limit = ContinuousClock.now + Self.startPatience
        while ContinuousClock.now < limit {
            guard server.process.isRunning else { throw Failure.didNotStart }
            var request = server.request("/health")
            request.timeoutInterval = 2
            if let (_, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure.didNotStart
    }

    /// Its memory comes back at once, and it starts again in two seconds. Returns whether it was open.
    @discardableResult
    func stop() -> Bool {
        starting?.cancel()
        guard let running else { return false }
        self.running = nil
        running.process.terminate()
        try? FileManager.default.removeItem(at: Self.record(in: home))
        return true
    }

    // MARK: - One that was left open

    /// Which process it is, in case the app is killed while it works.
    private static func record(in home: URL) -> URL { home.appendingPathComponent("server.pid") }

    private func closeForgotten() {
        guard let program else { return }
        Self.close(recordedIn: home, of: program)
    }

    private static func close(recordedIn home: URL, of program: URL) {
        let record = record(in: home)
        guard let text = try? String(contentsOf: record, encoding: .utf8), let identifier = Int32(text) else { return }
        // The number can be of another program by now.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        if proc_pidpath(identifier, &path, UInt32(path.count)) > 0,
           URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath() == program.resolvingSymlinksInPath() {
            kill(identifier, SIGTERM)
        }
        try? FileManager.default.removeItem(at: record)
    }

    /// When the app quits there is no time to wait for the actor.
    nonisolated func closeAtExit() {
        if let program { Self.close(recordedIn: home, of: program) }
    }

    // MARK: - Key and port

    private static func newKey() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    /// One that macOS says is free.
    static func freePort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure.didNotStart }
        defer { Darwin.close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isFound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
            }
        }
        guard isFound else { throw Failure.didNotStart }
        return UInt16(bigEndian: address.sin_port)
    }
}

/// The downloaded model, as one more of the ones that answer.
struct QwenClient: LocalLLMClient {
    let kind = AIProviderKind.qwen
    let displayName = QwenModel.name
    let maximumText = 60_000
    let keepsReading = true

    func isAvailable() async -> Bool { QwenModel.isDownloaded }

    func chat(system: String, user: String, temperature: Double) async throws -> String {
        try await ModelTurns.shared.whileItIsTheTurnOfTheAI {
            if await QwenServer.shared.processIdentifier == nil {
                await MainActor.run { ModelTurns.shared.isLoading = true }
                let opened: Result<Void, Error>
                do { opened = .success(try await QwenServer.shared.open()) } catch { opened = .failure(error) }
                await MainActor.run { ModelTurns.shared.isLoading = false }
                try opened.get()
            }
            return try await QwenServer.shared.answer(system: system, user: user, temperature: temperature)
        }
    }
}
