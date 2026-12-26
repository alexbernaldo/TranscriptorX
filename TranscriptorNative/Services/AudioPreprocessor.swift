import AVFoundation
import Foundation

/// The audio that an engine transcribes.
struct PreparedAudio {
    /// The original file, or a WAV of the workspace when it needed a conversion or a filter.
    let url: URL
    /// 16 kHz, mono.
    let samples: [Float]
    /// Filters that failed; the audio does not have them.
    let failedFilters: [AudioFilter]
    /// Where someone speaks. The search starts at once, while the engine works.
    let speech: Task<[TimeSpan], Error>

    init(url: URL, samples: [Float], failedFilters: [AudioFilter] = []) {
        self.url = url
        self.samples = samples
        self.failedFilters = failedFilters
        speech = Task { try await SpeechDetector.shared.speech(in: samples) }
    }
}

enum AudioFilter: String, CaseIterable {
    case isolateVoice, reduceNoise, evenVolume

    /// Shown when the filter fails and the transcription goes on without it.
    var failureText: String {
        switch self {
        case .isolateVoice: return TXL.t("filters.failed.voice", "No se pudo aislar la voz.")
        case .reduceNoise: return TXL.t("filters.failed.noise", "No se pudo reducir el ruido.")
        case .evenVolume: return TXL.t("filters.failed.volume", "No se pudo normalizar el volumen.")
        }
    }

    /// What the job shows while the filter works; nil when it is quick.
    fileprivate var toolName: String? {
        switch self {
        case .isolateVoice: return "Demucs"
        case .reduceNoise: return "DeepFilter"
        case .evenVolume: return nil
        }
    }
}

/// Opens the audio and applies the filters that the user chose, each one on the format it needs:
/// voice (44.1 kHz stereo) → noise (48 kHz) → volume → 16 kHz mono.
enum AudioPreprocessor {
    struct Format {
        let sampleRate: Int
        let channels: Int

        static let speech = Format(sampleRate: AudioLoader.speechSampleRate, channels: 1)
        static let voiceIsolation = Format(sampleRate: 44_100, channels: 2)
        static let noiseReduction = Format(sampleRate: 48_000, channels: 1)
    }

    static func prepare(
        _ file: URL, settings: TranscriptionSettings, in workspace: JobWorkspace, onPhase: ((JobPhase) -> Void)? = nil
    ) async throws -> PreparedAudio {
        let filters = filters(in: settings)
        let tools = filters.compactMap(\.toolName)
        onPhase?(.preprocessing(detail: tools.isEmpty ? nil : tools.joined(separator: " + ")))

        var current = file
        var failed: [AudioFilter] = []
        for filter in filters {
            do {
                current = try await apply(filter, to: current, in: workspace, onPhase: onPhase)
            } catch {
                try Task.checkCancellation()
                // Without FFmpeg there is no way to read this file, with or without the filter.
                if case PreprocessorError.ffmpegNotFound = error, !AudioLoader.canDecode(file) { throw error }
                AppLogger.shared.logError(error, context: "Filter \(filter.rawValue) failed; using the audio without it", category: .transcription)
                failed.append(filter)
            }
        }
        if !AudioLoader.canDecode(current) {
            current = try await convert(current, to: .speech, name: "speech", in: workspace)
        }
        return PreparedAudio(url: current, samples: try AudioLoader.samples(from: current), failedFilters: failed)
    }

    static func filters(in settings: TranscriptionSettings) -> [AudioFilter] {
        [(settings.isolateVoice, AudioFilter.isolateVoice), (settings.deepfilter, .reduceNoise), (settings.normalize, .evenVolume)]
            .filter(\.0).map(\.1)
    }

    private static func apply(
        _ filter: AudioFilter, to file: URL, in workspace: JobWorkspace, onPhase: ((JobPhase) -> Void)?
    ) async throws -> URL {
        switch filter {
        case .isolateVoice:
            let model = try await VoiceIsolationModel.shared.prepare { onPhase?(.downloadingVoiceModel(fraction: $0)) }
            onPhase?(.preprocessing(detail: filter.toolName))
            let stereo = try await convert(file, to: .voiceIsolation, name: "stereo", in: workspace)
            let voice = workspace.file("voice.wav")
            try await VoiceIsolator(modelURL: model).isolateVoice(of: stereo, to: voice) { fraction in
                onPhase?(.preprocessing(detail: "\(filter.toolName ?? "") · \(Int(fraction * 100)) %"))
            }
            return voice
        case .reduceNoise:
            return try await DeepFilterBridge.reduceNoise(
                of: try await convert(file, to: .noiseReduction, name: "noisy", in: workspace), in: workspace)
        case .evenVolume:
            let output = workspace.file("volume.wav")
            // EBU R128, at the level usual for speech.
            try await ffmpeg(["-i", file.path, "-af", "loudnorm=I=-16:TP=-1.5:LRA=11"] + arguments(for: .speech) + [output.path])
            return output
        }
    }

    // MARK: - Formats

    /// AVFoundation reads the usual formats; mkv, webm and ogg need FFmpeg.
    static func convert(_ file: URL, to format: Format, name: String, in workspace: JobWorkspace) async throws -> URL {
        let output = workspace.file("\(name).wav")
        guard AudioLoader.canDecode(file) else {
            try await ffmpeg(["-i", file.path] + arguments(for: format) + [output.path])
            return output
        }
        var options = ["-f", "WAVE", "-d", "LEI16@\(format.sampleRate)", "-c", "\(format.channels)"]
        // afconvert refuses to mix stereo into stereo.
        if try AVAudioFile(forReading: file).fileFormat.channelCount != format.channels { options.append("--mix") }
        let result = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/afconvert"), options + [file.path, output.path])
        guard result.status == 0 else { throw PreprocessorError.conversionFailed(result.standardError) }
        return output
    }

    private static func arguments(for format: Format) -> [String] {
        ["-vn", "-ar", "\(format.sampleRate)", "-ac", "\(format.channels)", "-c:a", "pcm_s16le"]
    }

    /// A copy that the app can play, for the formats that macOS does not open.
    static func playableCopy(of file: URL, in workspace: JobWorkspace) async throws -> URL {
        let output = workspace.file(file.deletingPathExtension().lastPathComponent + ".m4a")
        try await ffmpeg(["-i", file.path, "-vn", "-c:a", "aac", "-b:a", "128k", output.path])
        return output
    }

    private static func ffmpeg(_ arguments: [String]) async throws {
        guard let tool = ProcessRunner.find("ffmpeg") else { throw PreprocessorError.ffmpegNotFound }
        let result = try await ProcessRunner.run(tool, ["-nostdin", "-hide_banner", "-loglevel", "error", "-y"] + arguments)
        guard result.status == 0 else {
            throw PreprocessorError.conversionFailed(result.standardError.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

// MARK: - Errors

enum PreprocessorError: LocalizedError {
    case conversionFailed(String)
    case filterFailed(String)
    case emptyAudioFile
    case ffmpegNotFound

    private func localized(_ spanish: String, _ english: String) -> String {
        UserDefaults.standard.string(forKey: "app_ui_language") == "es" ? spanish : english
    }

    var errorDescription: String? {
        switch self {
        case .conversionFailed(let detail):
            return localized("Error al convertir audio: \(detail)", "Audio conversion failed: \(detail)")
        case .filterFailed(let detail):
            return localized("Error al aplicar el filtro: \(detail)", "The filter failed: \(detail)")
        case .emptyAudioFile:
            return localized("El archivo de audio está vacío", "The audio file is empty")
        case .ffmpegNotFound:
            return localized("FFmpeg no encontrado", "FFmpeg not found")
        }
    }
}
