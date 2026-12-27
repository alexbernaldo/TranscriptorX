import Foundation

/// Serves the `tx` CLI over a Unix domain socket. The app owns the engine;
/// clients only send requests and receive event streams.
final class CLIServer {
    static let shared = CLIServer()
    static let socketPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Transcriptor/cli.sock").path

    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "tx.cli.server")

    func start() {
        guard listenFD < 0 else { return }
        unlink(Self.socketPath)
        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            Self.socketPath.utf8CString.withUnsafeBytes { path in
                _ = memcpy(buf.baseAddress!, path.baseAddress!, min(path.count, buf.count))
            }
        }
        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        guard withUnsafePointer(to: &addr, { bind(listenFD, UnsafeRawPointer($0).assumingMemoryBound(to: sockaddr.self), addrLen) }) == 0 else {
            close(listenFD); listenFD = -1; return
        }
        // Only the current user may connect to the CLI socket.
        chmod(Self.socketPath, 0o600)
        _ = listen(listenFD, 5)

        let s = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: queue)
        s.setEventHandler { [weak self] in
            let client = accept(self!.listenFD, nil, nil)
            guard client >= 0 else { return }
            // Closing `tx` halfway must not kill the app with SIGPIPE.
            var enabled: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
            self?.handle(client: client)
        }
        s.resume()
        source = s
        AppLogger.shared.log("CLI server listening on cli.sock", category: .app)
    }

    func stop() {
        source?.cancel(); source = nil
        if listenFD >= 0 { close(listenFD); listenFD = -1 }
        unlink(Self.socketPath)
    }

    // MARK: - Client handling

    private func handle(client: Int32) {
        queue.async { [weak self] in
            guard let self else { close(client); return }
            // Bound how long a silent client can hold the serial worker.
            var tv = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            guard let data = self.readLine(fd: client),
                  let request = try? JSONDecoder().decode(CLIRequest.self, from: data) else {
                self.send(CLIServerEvent(type: .error, jobId: nil, text: nil, percent: nil,
                                         message: TXL.t("cli.error.request", "La petición no se entiende"), payload: nil), to: client)
                close(client)
                return
            }
            switch request.command {
            case .transcribe:
                // Keeps the fd open until the progress stream finishes.
                self.dispatchTranscribe(request, client: client)
            case .bench:
                self.dispatchBench(request, client: client)
            case .history:
                self.dispatchHistory(request, client: client)
            default:
                self.dispatch(request, client: client)
            }
        }
    }

    private func readLine(fd: Int32) -> Data? {
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 1024)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { return out.isEmpty ? nil : out }
            out.append(contentsOf: buf[0..<n])
            if out.count > 1_048_576 { return nil }
            if out.contains(0x0A) { return out }
        }
    }

    private func send(_ event: CLIServerEvent, to fd: Int32) {
        var payload = (try? JSONEncoder().encode(event)) ?? Data()
        payload.append(0x0A)
        payload.withUnsafeBytes { _ = write(fd, $0.baseAddress, payload.count) }
    }

    private func dispatch(_ req: CLIRequest, client: Int32) {
        switch req.command {
        case .version:
            let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
            send(CLIServerEvent(type: .version, jobId: nil, text: nil, percent: nil,
                                message: nil, payload: v), to: client)
        case .models:
            let visible = ModelCatalog.visible(showExperimental: true)
            let list: String
            if req.plain == true {
                list = visible.map { "\($0.id)\t\($0.displayName)" }.joined(separator: "\n")
            } else {
                let lines = visible.map { m in
                    let status = ModelStorageService.shared.isDownloaded(m.id) ? TXL.t("models.downloaded", "Descargado") : TXL.t("cli.models.notDownloaded", "No descargado")
                    return "\(m.displayName)\t\(m.id)\t\(m.engine.badge)\t\(status)\t\(ModelStorageService.shared.displaySize(for: m.id))"
                }
                list = ([TXL.t("cli.models.header", "Nombre\tID técnico\tMotor\tEstado\tTamaño")] + lines).joined(separator: "\n")
            }
            send(CLIServerEvent(type: .models, jobId: nil, text: nil, percent: nil,
                                message: nil, payload: list), to: client)
        case .transcribe, .bench, .history:
            break
        }
        close(client)
    }

    private func sendError(_ message: String, to client: Int32) {
        send(CLIServerEvent(type: .error, jobId: nil, text: nil, percent: nil,
                            message: message, payload: nil), to: client)
        close(client)
    }

    /// Settings of a request, or nil when it names an unknown model.
    private func makeSettings(for req: CLIRequest) -> TranscriptionSettings? {
        var settings = TranscriptionSettings.default
        if let lang = req.language { settings.language = SpokenLanguages.base(lang) ?? "auto" }
        guard let rawModel = req.model?.lowercased() else { return settings }
        if rawModel == ModelSelection.autoToken || rawModel.hasPrefix("autom") {
            settings.selectedModelId = ModelSelection.autoToken
        } else if let matched = ModelCatalog.descriptor(matching: rawModel) {
            settings.selectedModelId = matched.id
        } else {
            return nil
        }
        return settings
    }

    /// What an agent asks through `tx mcp`. It only reads, and only when the user has turned it on.
    private func dispatchHistory(_ req: CLIRequest, client: Int32) {
        guard HistoryTools.isOn else {
            return sendError(TXL.t("mcp.off", "El acceso de agentes está apagado. Actívalo en Transcriptor X › Ajustes › Exportar y conectar."), to: client)
        }
        Task {
            do {
                let text = try await HistoryTools.run(req.tool ?? "", req.arguments ?? [:])
                send(CLIServerEvent(type: .history, jobId: nil, text: nil, percent: nil, message: nil, payload: text), to: client)
                close(client)
            } catch { sendError(error.localizedDescription, to: client) }
        }
    }

    private func dispatchBench(_ req: CLIRequest, client: Int32) {
        guard let path = req.paths.first, req.paths.count == 1 else {
            return sendError(TXL.t("cli.error.oneFile", "Indica un solo archivo de audio o vídeo."), to: client)
        }
        let file = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileInputService.isSupported(file), FileManager.default.fileExists(atPath: file.path) else {
            return sendError(TXL.f("cli.error.unsupported", "No es un archivo de audio o vídeo admitido: %@", path), to: client)
        }
        guard var settings = makeSettings(for: req) else {
            return sendError(TXL.f("cli.error.unknownModel", "No existe el modelo %@. «tx models» los muestra todos.", req.model ?? ""), to: client)
        }
        settings.enableDiarization = req.speakers == true
        Task { [settings] in
            do {
                let (report, text) = try await BenchRunner.run(file: file, settings: settings)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let payload = String(decoding: try encoder.encode(report), as: UTF8.self)
                send(CLIServerEvent(type: .bench, jobId: nil, text: text, percent: nil,
                                    message: nil, payload: payload), to: client)
                close(client)
            } catch {
                sendError(error.localizedDescription, to: client)
            }
        }
    }

    private func dispatchTranscribe(_ req: CLIRequest, client: Int32) {
        let urls = req.paths.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            .filter { FileInputService.isSupported($0) }
        guard !urls.isEmpty else {
            return sendError(TXL.t("cli.error.noFiles", "No hay ningún archivo de audio o vídeo admitido."), to: client)
        }
        guard let settings = makeSettings(for: req) else {
            return sendError(TXL.f("cli.error.unknownModel", "No existe el modelo %@. «tx models» los muestra todos.", req.model ?? ""), to: client)
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { close(client); return }
            let ids = JobManager.shared.enqueue(
                files: urls.map { (url: $0, name: $0.lastPathComponent, duration: nil) },
                settings: settings,
                userInitiated: true
            )
            self.send(CLIServerEvent(type: .accepted, jobId: ids.first, text: nil, percent: 0,
                                     message: nil, payload: TXL.n("cli.enqueued", "%d archivo en la cola", "%d archivos en la cola", ids.count)), to: client)
            guard let lastId = ids.last else { close(client); return }
            self.stream(lastId: lastId, client: client)
        }
    }

    /// How the download of a model goes, or why the job cannot go on.
    @MainActor
    static func wait(for modelId: String) -> (text: String, percent: Int, failure: String?) {
        let name = ModelCatalog.descriptor(id: modelId)?.displayName ?? modelId
        switch ModelDownloadCenter.shared.state(for: modelId) {
        case .downloading(let received, let total) where total > 0:
            return (TXL.f("model.downloading.bytes", "Descargando %@ · %@ de %@", name, TXFormat.bytes(received), TXFormat.bytes(total)),
                    Int(100 * received / total), nil)
        case .downloading, .pending:
            return (TXL.f("model.downloading", "Descargando %@…", name), 0, nil)
        case .failed(let reason):
            return ("", 0, TXL.f("model.downloadFailed.title", "No se pudo descargar %@", name) + " · " + reason)
        case nil:
            return ("", 0, TXL.f("model.notDownloaded", "%@ no está descargado", name))
        }
    }

    /// Stream events until the last job leaves the queue (poll 300 ms — v1).
    private func stream(lastId: UUID, client: Int32) {
        DispatchQueue.global().async { [weak self] in
            var finished = false
            var saidPercent = -1
            while !finished {
                Thread.sleep(forTimeInterval: 0.3)
                let snapshot = DispatchQueue.main.sync { JobManager.shared.jobs }
                guard let job = snapshot.first(where: { $0.id == lastId }) else {
                    self?.send(CLIServerEvent(type: .completed, jobId: lastId, text: nil,
                                              percent: 100, message: nil, payload: nil), to: client)
                    finished = true; break
                }
                if job.status == .completed || job.status == .failed || job.status == .cancelled {
                    if job.status == .completed {
                        let text = job.result?.plainText ?? ""
                        self?.send(CLIServerEvent(type: .completed, jobId: lastId, text: text,
                                                  percent: 100, message: nil, payload: nil), to: client)
                    } else {
                        self?.send(CLIServerEvent(type: .failed, jobId: lastId, text: nil,
                                                  percent: nil, message: job.errorMessage, payload: nil), to: client)
                    }
                    finished = true
                } else if job.status == .waitingModel {
                    let modelId = job.settings.selectedModelId
                    let wait = DispatchQueue.main.sync { Self.wait(for: modelId) }
                    if let failure = wait.failure {
                        self?.send(CLIServerEvent(type: .failed, jobId: lastId, text: nil,
                                                  percent: nil, message: failure, payload: nil), to: client)
                        finished = true
                    } else if wait.percent / 10 != saidPercent / 10 || saidPercent < 0 {
                        saidPercent = wait.percent
                        self?.send(CLIServerEvent(type: .partial, jobId: lastId, text: wait.text + "\n",
                                                  percent: nil, message: nil, payload: nil), to: client)
                    }
                } else {
                    let streaming = job.streamingText
                    if !streaming.isEmpty {
                        self?.send(CLIServerEvent(type: .partial, jobId: lastId, text: streaming,
                                                  percent: job.progress, message: nil, payload: nil), to: client)
                    }
                }
            }
            self?.send(CLIServerEvent(type: .completed, jobId: nil, text: nil, percent: nil,
                                      message: nil, payload: "stream-end"), to: client)
            close(client)
        }
    }
}
