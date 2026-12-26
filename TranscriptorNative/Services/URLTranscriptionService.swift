import Foundation

/// Links: the subtitles of a YouTube video, or the audio of any site, with yt-dlp.
final class URLTranscriptionService: ObservableObject, @unchecked Sendable {
    static let shared = URLTranscriptionService()

    @Published var progress: Double = 0
    /// Real values parsed from yt-dlp ("34.0% of 80.00MiB"); nil when the tool does not report them.
    @Published var downloadedBytes: Int64?
    @Published var totalBytes: Int64?
    /// Raw tool output kept for «Detalles técnicos».
    @Published var lastToolOutput: String = ""
    @Published var error: TranscriptionError?

    struct Subtitles {
        let title: String?
        let language: String
        let segments: [TranscriptionSegment]
    }

    struct Download {
        let file: URL
        let title: String?
    }

    enum TranscriptionError: LocalizedError {
        case invalidURL
        case downloadFailed(String)
        case dependencyMissing(String)
        case cancelled
        // Errores granulares de YouTube (#14)
        case videoPrivate
        case videoRegionBlocked
        case videoAgeRestricted
        case videoUnavailable
        case cookiesRequired
        case subtitlesDisabled

        private var isSpanishUI: Bool {
            UserDefaults.standard.string(forKey: "app_ui_language") == "es"
        }

        private func localized(_ spanish: String, _ english: String) -> String {
            isSpanishUI ? spanish : english
        }
        
        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return localized("URL inválida", "Invalid URL")
            case .downloadFailed(let msg):
                return localized("Error de descarga: \(msg)", "Download error: \(msg)")
            case .dependencyMissing(let dep):
                return localized("Dependencia faltante: \(dep)", "Missing dependency: \(dep)")
            case .cancelled:
                return localized("Operación cancelada", "Operation cancelled")
            case .videoPrivate:
                return localized("Este vídeo es privado", "This video is private")
            case .videoRegionBlocked:
                return localized("Este vídeo no está disponible en tu región", "This video is not available in your region")
            case .videoAgeRestricted:
                return localized("Este vídeo tiene restricción de edad", "This video is age-restricted")
            case .videoUnavailable:
                return localized("El vídeo no existe o fue eliminado", "The video does not exist or was removed")
            case .cookiesRequired:
                return localized("YouTube requiere iniciar sesión para este vídeo", "YouTube requires sign-in for this video")
            case .subtitlesDisabled:
                return localized("El vídeo no tiene subtítulos", "The video has no subtitles")
            }
        }
    }
    
    // MARK: - Errores de yt-dlp

    /// Clasifica la salida de yt-dlp en un error concreto.
    /// Devuelve `nil` si no hay coincidencia (el llamador decide el fallback).
    static func classifyYouTubeError(output: String) -> TranscriptionError? {
        let o = output.lowercased()
        if o.contains("private video") || o.contains("video is private") || o.contains("este vídeo es privado") {
            return .videoPrivate
        }
        if o.contains("uploader has not made this video available")
            || o.contains("not available in your country")
            || o.contains("not available in your region") {
            return .videoRegionBlocked
        }
        if (o.contains("age") && o.contains("restricted")) || o.contains("sign in to confirm your age") {
            return .videoAgeRestricted
        }
        if o.contains("video unavailable") || o.contains("video is unavailable")
            || o.contains("has been removed") || o.contains("does not exist")
            || o.contains("no se encontró") || o.contains("404") {
            return .videoUnavailable
        }
        if o.contains("sign in to confirm") || o.contains("use --cookies") || o.contains("confirm your identity")
            || (o.contains("cookies") && o.contains("required")) {
            return .cookiesRequired
        }
        if o.contains("no subtitles") || o.contains("no subtitle") || o.contains("subtitles are disabled")
            || o.contains("subtitles disabled") {
            return .subtitlesDisabled
        }
        return nil
    }
    
    /// Parses a yt-dlp progress line: "[download]  34.0% of ~ 80.00MiB at ...".
    static func parseYtDlpProgress(_ output: String) -> (percent: Double?, totalBytes: Int64?) {
        guard let pr = output.range(of: #"(\d+(?:\.\d+)?)%"#, options: .regularExpression, range: nil, locale: nil),
              let percent = Double(output[pr].dropLast()) else { return (nil, nil) }
        var total: Int64?
        if let sr = output.range(of: #"of\s+~?\s*(\d+(?:\.\d+)?)\s*(KiB|MiB|GiB|B)"#, options: .regularExpression) {
            let piece = String(output[sr])
            let numberRange = piece.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression)!
            let value = Double(piece[numberRange]) ?? 0
            let multiplier: Double = piece.hasSuffix("GiB") ? 1_073_741_824 : piece.hasSuffix("MiB") ? 1_048_576 : piece.hasSuffix("KiB") ? 1024 : 1
            total = Int64(value * multiplier)
        }
        return (percent, total)
    }
    
    /// Como `classifyYouTubeError` pero con fallback genérico; el mensaje
    /// conserva la salida de yt-dlp truncada a 200 chars para diagnóstico.
    static func classifyYtDlpError(output: String, exitCode: Int32) -> TranscriptionError {
        if let classified = classifyYouTubeError(output: output) {
            return classified
        }
        let detail = output.prefix(200).trimmingCharacters(in: .whitespacesAndNewlines)
        return .downloadFailed(detail.isEmpty ? "yt-dlp failed (exit \(exitCode))" : String(detail))
    }
    
    private var isSpanishUI: Bool {
        UserDefaults.standard.string(forKey: "app_ui_language") == "es"
    }

    private func localized(_ spanish: String, _ english: String) -> String {
        isSpanishUI ? spanish : english
    }

    private init() {}

    // MARK: - Subtitles

    /// The subtitles in `language` («auto» is the one of the video); nil, with `error`, when there are none.
    func subtitles(of link: String, language: String) async -> Subtitles? {
        guard let ytdlp = await start() else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("url_subtitles_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let info = try await ProcessRunner.run(ytdlp, ["-J", "--no-playlist", "--skip-download", link])
            guard info.status == 0 else {
                return await fail(Self.classifyYtDlpError(output: info.standardError, exitCode: info.status), info.standardError)
            }
            let video = try JSONDecoder().decode(VideoInfo.self, from: info.standardOutput)
            guard let track = SubtitleTrack.best(in: video, for: language) else { return await fail(.subtitlesDisabled, info.standardError) }

            let page = folder.appendingPathComponent("video.json")
            try info.standardOutput.write(to: page)
            let output = try await ProcessRunner.run(ytdlp, [
                "--load-info-json", page.path, "--skip-download",
                track.isAutomatic ? "--write-auto-subs" : "--write-subs",
                "--sub-langs", track.name, "--sub-format", "json3",
                "-o", folder.appendingPathComponent("video").path,
            ])
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            guard output.status == 0, let file = files.first(where: { $0.pathExtension == "json3" }) else {
                return await fail(Self.classifyYtDlpError(output: output.standardError, exitCode: output.status), output.standardError)
            }
            let segments = SubtitleCueBuilder.segments(from: SubtitleCueBuilder.cues(fromJSON3: try Data(contentsOf: file)))
            guard !segments.isEmpty else { return await fail(.subtitlesDisabled, output.text) }
            AppLogger.shared.log("Subtitles of the link: \(track.name), \(segments.count) segments", category: .transcription)
            return Subtitles(title: video.title, language: track.language, segments: segments)
        } catch is CancellationError {
            return nil
        } catch {
            return await fail(.downloadFailed(localized("No se pudieron obtener los subtítulos", "The subtitles could not be fetched")), error.localizedDescription)
        }
    }

    // MARK: - Audio

    static let downloadPrefix = "url_audio_"

    /// The audio of the link and the title of its page; nil, with `error`, when it cannot be downloaded.
    func downloadAudio(of link: String) async -> Download? {
        guard let ytdlp = await start() else { return nil }
        let folder = FileManager.default.temporaryDirectory
        let prefix = "\(Self.downloadPrefix)\(UUID().uuidString.lowercased())_"
        let titleFile = folder.appendingPathComponent(prefix + "title.txt")
        defer { try? FileManager.default.removeItem(at: titleFile) }

        // yt-dlp writes «[download]» progress to stdout and «ERROR:» lines to stderr.
        // Both are kept so errors can be classified (spec 8.3).
        let log = ToolOutputBuffer()
        let output: ProcessOutput
        do {
            output = try await ProcessRunner.run(ytdlp, [
                // As the site has it: converting it would take time and lose quality.
                "-f", "bestaudio[ext=m4a]/bestaudio/best",
                "-o", folder.appendingPathComponent("\(prefix)%(id)s.%(ext)s").path,
                "--print-to-file", "before_dl:%(title)s", titleFile.path,
                "--no-playlist",
                "--progress", "--newline",
                link,
            ]) { [weak self] text in
                let snapshot = log.append(text)
                let parsed = Self.parseYtDlpProgress(text)
                Task { @MainActor in self?.show(parsed, output: snapshot) }
            }
        } catch is CancellationError {
            return nil
        } catch {
            return await fail(.downloadFailed(localized("No se pudo iniciar la descarga", "Could not start the download")), error.localizedDescription)
        }

        let text = log.append("")
        guard output.status == 0 else {
            return await fail(Self.classifyYtDlpError(output: text, exitCode: output.status), text)
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let file = files.first(where: {
            $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension != "part" && $0.lastPathComponent != titleFile.lastPathComponent
        }) else {
            return await fail(Self.classifyYouTubeError(output: text)
                ?? .downloadFailed(localized("No se encontró el archivo descargado", "Downloaded file not found")), text)
        }
        let title = (try? String(contentsOf: titleFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Download(file: file, title: title.flatMap { $0.isEmpty ? nil : $0 })
    }

    @MainActor
    func cancel() {
        error = .cancelled
        progress = 0
    }

    /// Forgets the previous link and finds yt-dlp.
    @MainActor
    private func start() -> URL? {
        progress = 0.1
        downloadedBytes = nil
        totalBytes = nil
        lastToolOutput = ""
        error = nil
        if let ytdlp = ProcessRunner.find("yt-dlp") { return ytdlp }
        return fail(.dependencyMissing(localized(
            "yt-dlp no está instalado. Instálalo con: brew install yt-dlp",
            "yt-dlp is not installed. Install it with: brew install yt-dlp")), "")
    }

    @MainActor
    private func show(_ parsed: (percent: Double?, totalBytes: Int64?), output: String) {
        lastToolOutput = String(output.suffix(20_000))
        guard let percent = parsed.percent else { return }
        progress = 0.1 + (percent / 100.0) * 0.8
        if let total = parsed.totalBytes {
            totalBytes = total
            downloadedBytes = Int64(Double(total) * percent / 100.0)
        }
    }

    @MainActor
    private func fail<T>(_ error: TranscriptionError, _ output: String) -> T? {
        AppLogger.shared.log("yt-dlp failed: \(output)", level: .error, category: .transcription)
        lastToolOutput = String(output.suffix(20_000))
        self.error = error
        return nil
    }
}

// MARK: - Subtitle tracks

/// What the app reads of the page that yt-dlp describes.
struct VideoInfo: Decodable {
    let title: String?
    let language: String?
    let subtitles: [String: [Format]]?
    let automaticCaptions: [String: [Format]]?

    struct Format: Decodable {
        let ext: String?
    }

    enum CodingKeys: String, CodingKey {
        case title, language, subtitles
        case automaticCaptions = "automatic_captions"
    }
}

/// One of the subtitles of a video.
struct SubtitleTrack: Equatable {
    /// As yt-dlp names it: «es-419», «en-orig».
    let name: String
    let isAutomatic: Bool

    var language: String { Self.base(name) }

    /// The ones written by people first, in the language of the job or else in the one of the video, and
    /// then the automatic ones of the video. A machine translation is worse than transcribing the audio.
    /// Some videos do not say their language: English is the most likely one.
    static func best(in video: VideoInfo, for language: String) -> SubtitleTrack? {
        let written = names(video.subtitles)
        let automatic = names(video.automaticCaptions)
        let spoken = video.language.map(base) ?? automatic.first { $0.hasSuffix("-orig") }.map(base) ?? (automatic.count == 1 ? base(automatic[0]) : nil)
        let wanted = language == "auto" || language.isEmpty ? spoken : base(language)

        func track(_ names: [String], _ code: String?, isAutomatic: Bool) -> SubtitleTrack? {
            guard let code else { return nil }
            let name = names.first { $0 == "\(code)-orig" } ?? names.first { $0 == code } ?? names.first { base($0) == code }
            return name.map { SubtitleTrack(name: $0, isAutomatic: isAutomatic) }
        }
        return track(written, wanted, isAutomatic: false)
            ?? track(written, spoken, isAutomatic: false)
            ?? track(automatic, spoken, isAutomatic: true)
            ?? track(written, "en", isAutomatic: false)
            ?? written.first.map { SubtitleTrack(name: $0, isAutomatic: false) }
    }

    private static func names(_ tracks: [String: [VideoInfo.Format]]?) -> [String] {
        (tracks ?? [:]).filter { $0.value.contains { $0.ext == "json3" } }.keys.sorted()
    }

    private static func base(_ code: String) -> String { String(code.prefix { $0 != "-" }).lowercased() }
}

/// Thread-safe accumulator for a tool's stdout + stderr.
final class ToolOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    /// Appends and returns the whole output so far.
    func append(_ more: String) -> String {
        lock.lock(); defer { lock.unlock() }
        text += more
        return text
    }
}
