import Foundation

// MARK: - Transcription Segment (for interactive viewer)
public struct TranscriptionSegment: Identifiable, Codable, Equatable {
    public let id: UUID
    public var startTime: TimeInterval  // segundos
    public var endTime: TimeInterval
    public var text: String
    public var speaker: Int?            // nil si no hay diarización, 0,1,2... si hay (var: merge #8)
    public var isFavorite: Bool
    public var isDeleted: Bool
    public var originalText: String?    // non-nil after first text edit (stores original)
    public var editHistory: [String]    // previous versions (oldest -> newest)
    public var words: [WordTimestamp]?  // nil = sin datos (JSON antiguo o flag no usado)
    public var translations: [String: String]? = nil
    
    public struct WordTimestamp: Codable, Equatable {
        public let start: TimeInterval   // segundos
        public let end: TimeInterval
        public let text: String          // incluye el espacio inicial si lo traía el token
        /// Seguridad del motor (0…1). Solo se guarda en las palabras menos seguras; `nil` = segura o sin dato.
        public let confidence: Float?

        static let storedConfidenceLimit: Float = 0.8

        public init(start: TimeInterval, end: TimeInterval, text: String, confidence: Float? = nil) {
            self.start = start
            self.end = end
            self.text = text
            self.confidence = confidence
        }
    }
    
    public init(id: UUID = UUID(), startTime: TimeInterval, endTime: TimeInterval, text: String, speaker: Int? = nil, isFavorite: Bool = false, isDeleted: Bool = false, originalText: String? = nil, editHistory: [String] = [], words: [WordTimestamp]? = nil, translations: [String: String]? = nil) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
        self.speaker = speaker
        self.isFavorite = isFavorite
        self.isDeleted = isDeleted
        self.originalText = originalText
        self.editHistory = editHistory
        self.words = words
        self.translations = translations
    }
    
    // Backward-compatible decoding: old JSON won't have new fields
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        startTime = try container.decode(TimeInterval.self, forKey: .startTime)
        endTime = try container.decode(TimeInterval.self, forKey: .endTime)
        text = try container.decode(String.self, forKey: .text)
        speaker = try container.decodeIfPresent(Int.self, forKey: .speaker)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isDeleted = try container.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
        originalText = try container.decodeIfPresent(String.self, forKey: .originalText)
        editHistory = try container.decodeIfPresent([String].self, forKey: .editHistory) ?? []
        words = try container.decodeIfPresent([WordTimestamp].self, forKey: .words)
        translations = try container.decodeIfPresent([String: String].self, forKey: .translations)
    }
    
    /// Create a copy with updated text, preserving original and history.
    func withText(_ newText: String) -> TranscriptionSegment {
        var copy = TranscriptionSegment(
            id: self.id,
            startTime: self.startTime,
            endTime: self.endTime,
            text: self.text,
            speaker: self.speaker,
            isFavorite: self.isFavorite,
            isDeleted: self.isDeleted,
            originalText: self.originalText,
            editHistory: self.editHistory,
            words: self.words,
            translations: self.translations
        )
        guard newText != self.text else { return copy }
        if copy.originalText == nil {
            copy.originalText = self.text
        }
        if copy.editHistory.last != self.text {
            copy.editHistory.append(self.text)
        }
        copy.text = newText
        return copy
    }
    
    var formattedTimeRange: String {
        let start = formatTime(startTime)
        let end = formatTime(endTime)
        return "\(start) → \(end)"
    }
    
    var formattedStartTime: String {
        formatTime(startTime)
    }
    
    private func formatTime(_ seconds: TimeInterval) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

// MARK: - Transcription Result
struct TranscriptionResult {
    var segments: [TranscriptionSegment]
    var plainText: String
    var showTimestamps: Bool
    /// Speakers were requested but could not be identified (the text is still saved).
    var speakerDetectionError: String?
    /// Speech heard by the detector that has no text after a second listen; nil when it was not checked.
    var unheardSpans: [TimeSpan]?
    /// Audio filters that failed, so the text comes from the audio without them.
    var failedFilters: [AudioFilter] = []
    /// Names that the recording already gives, by number of speaker.
    var speakerNames: [String: String]?
    /// What the engine says that is spoken; nil when it does not know.
    var language: String?
    
    init(segments: [TranscriptionSegment] = [], showTimestamps: Bool = true) {
        self.segments = segments
        self.plainText = segments.map { $0.text }.joined(separator: " ")
        self.showTimestamps = showTimestamps
    }
    
    init(plainText: String) {
        self.segments = []
        self.plainText = plainText
        self.showTimestamps = false
    }
    
    /// Generate SRT subtitle format
    func toSRT(speakerNames: [String: String]? = nil) -> String {
        var srt = ""
        let activeSegments = segments.filter { !$0.isDeleted }
        for (index, segment) in activeSegments.enumerated() {
            srt += "\(index + 1)\n"
            srt += "\(formatSRTTime(segment.startTime)) --> \(formatSRTTime(segment.endTime))\n"
            
            // Add speaker prefix if diarization is enabled
            if let speaker = segment.speaker {
                let name = speakerNames?["\(speaker)"] ?? TXL.f("speaker.default", "Hablante %d", speaker + 1)
                srt += "[\(name)] "
            }
            srt += "\(segment.text)\n\n"
        }
        return srt
    }
    
    /// Generate VTT subtitle format
    func toVTT(speakerNames: [String: String]? = nil) -> String {
        var vtt = "WEBVTT\n\n"
        let activeSegments = segments.filter { !$0.isDeleted }
        for segment in activeSegments {
            vtt += "\(formatVTTTime(segment.startTime)) --> \(formatVTTTime(segment.endTime))\n"
            
            if let speaker = segment.speaker {
                let name = speakerNames?["\(speaker)"] ?? TXL.f("speaker.default", "Hablante %d", speaker + 1)
                vtt += "<v \(name)>"
            }
            vtt += "\(segment.text)\n\n"
        }
        return vtt
    }
    
    private func formatSRTTime(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds) / 3600
        let mins = (Int(seconds) % 3600) / 60
        let secs = Int(seconds) % 60
        let ms = Int((seconds.truncatingRemainder(dividingBy: 1)) * 1000)
        return String(format: "%02d:%02d:%02d,%03d", hours, mins, secs, ms)
    }
    
    private func formatVTTTime(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds) / 3600
        let mins = (Int(seconds) % 3600) / 60
        let secs = Int(seconds) % 60
        let ms = Int((seconds.truncatingRemainder(dividingBy: 1)) * 1000)
        return String(format: "%02d:%02d:%02d.%03d", hours, mins, secs, ms)
    }
}

// MARK: - Audio File
struct AudioFile: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let size: Int64
    var duration: TimeInterval?
    
    var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
    
    var formattedDuration: String {
        guard let duration = duration else { return "--:--" }
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

// MARK: - Settings
struct TranscriptionSettings: Codable, Equatable {
    var language: String = "auto"             // detect the language by default
    /// ID técnico, o «auto» (Automático: el resolver elige el modelo al crear el trabajo).
    var selectedModelId: String = "auto"
    
    // Preprocessing options
    var deepfilter: Bool = false       // DeepFilterNet noise reduction
    var isolateVoice: Bool = false     // Demucs voice separation
    var normalize: Bool = false        // EBU R128 normalization
    
    // VAD options
    var useVAD: Bool = true                    // Whisper only hears the speech
    var vadThreshold: Double = 0.6             // VAD threshold (0.5-0.8 recommended)
    var vadMinSilenceDuration: Int = 700       // Min silence to split (ms)
    var vadMinSpeechDuration: Int = 250        // Min speech duration (ms)
    var vadSpeechPad: Int = 30                 // Padding around speech (ms)
    
    // Whisper decoding options
    var temperature: Double = 0.0              // 0 = deterministic, higher = creative
    var noSpeechThreshold: Double = 0.6        // Threshold for detecting no speech
    var entropyThreshold: Double = 2.4         // Entropy threshold for decoder fail
    var beamSize: Int = 5                      // Beam search size
    var bestOf: Int = 5                        // Best candidates to keep
    var suppressNonSpeech: Bool = true         // Suppress non-speech tokens
    
    /// Only for Cohere models; `nil` (settings saved by earlier versions) means clean.
    var transcriptStyle: TranscriptStyle?

    // Diarization (speaker detection)
    var enableDiarization: Bool = false        // Enable tinydiarize for speaker turns
    
    // CoreML Neural Engine acceleration
    var useCoreML: Bool = false                 // Use Neural Engine when available
    
    // Output options
    var timestamps: Bool = true                // Generate timestamps (needed for interactive viewer)
    var translate: Bool = false
    var keepAudioFileInHistory: Bool = true    // Persist audio in app history for later playback
    
    // Context prompt for better accuracy
    var initialPrompt: String = ""             // Initial context prompt
    /// What the user says of this audio. Never a default: each file has its own.
    var context: String?
    /// What the user wrote while it was recorded.
    var notes: String?
    /// How many people speak, when the user knows it. Never a default either.
    var speakerCount: Int?
    /// What is known of a recording besides its sound.
    var recording: RecordingDetails?

    /// What can be the default: the rest is of one audio.
    var withoutOwnDetails: TranscriptionSettings {
        var settings = self
        (settings.context, settings.notes, settings.speakerCount, settings.recording) = (nil, nil, nil, nil)
        return settings
    }
    
    // Export options
    var exportStyle: ExportStyle = .segments
    var exportGrouping: ExportGroupingPreference = .none
    var exportUseMilliseconds: Bool = false
    var exportFavoritesOnly: Bool = false
    var exportFPS: Int = 25                    // solo avid (25 / 30)
    
    // Meeting detection (#7)
    var autoDetectMeetings: Bool = true
    
    static let `default` = TranscriptionSettings()
    
    // Presets for different scenarios
    static let lecture = TranscriptionSettings(
        language: "auto",
        selectedModelId: "auto",
        useVAD: true,
        vadThreshold: 0.6,
        vadMinSilenceDuration: 700,
        temperature: 0.0,
        suppressNonSpeech: true,
        enableDiarization: true
    )
    
    static let podcast = TranscriptionSettings(
        language: "auto",
        selectedModelId: "auto",
        useVAD: true,
        vadThreshold: 0.5,
        vadMinSilenceDuration: 500,
        temperature: 0.0,
        suppressNonSpeech: true,
        enableDiarization: true
    )
    
    static let interview = TranscriptionSettings(
        language: "auto",
        selectedModelId: "large-v3-turbo",
        useVAD: true,
        vadThreshold: 0.5,
        temperature: 0.0,
        enableDiarization: true,
        timestamps: true
    )
}

/// The meeting in the calendar and what the user marks while it is recorded.
struct RecordingDetails: Codable, Equatable {
    var title: String?
    var guests: [String] = []
    var marks: [TimeInterval] = []
}

// MARK: - Export Format
enum ExportStyle: String, Codable, CaseIterable, Identifiable {
    case fullTranscript, segments, subtitles, whisper
    var id: String { rawValue }
}

enum ExportGroupingPreference: String, Codable, CaseIterable, Identifiable {
    case none, words, sentences, people
    var id: String { rawValue }
}

enum ExportFormat: String, CaseIterable {
    case txt  = "txt"
    case srt  = "srt"
    case vtt  = "vtt"
    case md   = "md"
    case csv  = "csv"
    case html = "html"
    case pdf  = "pdf"
    case docx = "docx"
    case json = "json"
    case avid = "avid"
    
}

// MARK: - Transcription (Saved Item)
struct Transcription: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var text: String
    var language: String
    var duration: TimeInterval
    var createdAt: Date
    var isFavorite: Bool
    var sourceURL: URL?
    var segments: [TranscriptionSegment]?
    var aiTitle: String?
    var aiSummary: String?
    var aiTags: [String]?
    /// Full-text translations keyed by language code (e.g. "en"). Local-only.
    var fullTextTranslations: [String: String]?
    /// Nombres de hablantes por índice (claves String "0","1",…). #8
    var speakerNames: [String: String]?
    /// ID técnico y motor con que se generó la transcripción. `nil` = registro anterior («Desconocido»).
    var modelId: String?
    var engine: String?
    var engineVersion: String?
    var anomalyDismissed: Bool? = nil
    /// Voz sin texto tras la segunda escucha.
    var unheardSpans: [TimeSpan]? = nil
    /// Versión que se muestra y la otra. `nil` = motor sin versiones o registro anterior.
    var transcriptStyle: TranscriptStyle? = nil
    var alternate: TranscriptVersion? = nil
    /// What the user said of the audio, to transcribe it again with the same.
    var context: String? = nil
    /// The recording it comes from, which goes away with the document.
    var recordingURL: URL? = nil
    /// Names of known voices that the user has not accepted yet, by number of speaker.
    var suggestedNames: [String: String]? = nil
    /// Names that the app has put because of what is said, by number of speaker, until the user has seen them.
    var spokenNames: [String: SpokenName]? = nil
    /// What the user wrote while it was recorded, and the notes that the AI has taken.
    var ownNotes: String? = nil
    var meetingNotes: MeetingNotes? = nil
    /// Who was invited to the meeting, to propose their names.
    var guests: [String]? = nil
    /// The moments that the user marked while it was recorded.
    var marks: [TimeInterval]? = nil
    /// A recording kept without its text, and how it has to be transcribed.
    var pendingSettings: TranscriptionSettings? = nil

    /// The language of what is still not transcribed.
    static let noLanguage = "und"
    
    init(
        id: UUID = UUID(),
        title: String,
        text: String,
        language: String = "es",
        duration: TimeInterval = 0,
        createdAt: Date = Date(),
        isFavorite: Bool = false,
        sourceURL: URL? = nil,
        segments: [TranscriptionSegment]? = nil,
        aiTitle: String? = nil,
        aiSummary: String? = nil,
        aiTags: [String]? = nil,
        fullTextTranslations: [String: String]? = nil,
        speakerNames: [String: String]? = nil,
        modelId: String? = nil,
        engine: String? = nil,
        engineVersion: String? = nil,
        anomalyDismissed: Bool? = nil,
        unheardSpans: [TimeSpan]? = nil
    ) {
        self.unheardSpans = unheardSpans
        self.modelId = modelId
        self.engine = engine
        self.engineVersion = engineVersion
        self.id = id
        self.title = title
        self.text = text
        self.language = language
        self.duration = duration
        self.createdAt = createdAt
        self.isFavorite = isFavorite
        self.sourceURL = sourceURL
        self.segments = segments
        self.aiTitle = aiTitle
        self.aiSummary = aiSummary
        self.aiTags = aiTags
        self.fullTextTranslations = fullTextTranslations
        self.speakerNames = speakerNames
        self.anomalyDismissed = anomalyDismissed
    }
    
    /// The same document as another one of the history.
    func copy(titled title: String) -> Transcription {
        var copy = Transcription(
            title: title, text: text, language: language, duration: duration, createdAt: createdAt, isFavorite: isFavorite,
            sourceURL: sourceURL, segments: segments, aiTitle: aiTitle, aiSummary: aiSummary, aiTags: aiTags,
            fullTextTranslations: fullTextTranslations, speakerNames: speakerNames, modelId: modelId, engine: engine,
            engineVersion: engineVersion, anomalyDismissed: anomalyDismissed, unheardSpans: unheardSpans)
        copy.transcriptStyle = transcriptStyle
        copy.alternate = alternate
        copy.context = context
        copy.ownNotes = ownNotes
        copy.meetingNotes = meetingNotes
        copy.guests = guests
        copy.marks = marks
        copy.pendingSettings = pendingSettings
        return copy
    }

    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    var formattedDate: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: createdAt, relativeTo: Date())
    }
    
    /// Set of translation languages available in fullTextTranslations and segments, sorted alphabetically.
    var translationLanguages: [String] {
        var languages = Set<String>()
        if let full = fullTextTranslations {
            languages.formUnion(full.keys)
        }
        if let segs = segments {
            for seg in segs {
                if let trans = seg.translations {
                    languages.formUnion(trans.keys)
                }
            }
        }
        return languages.sorted()
    }
    
    /// Returns a copy of self translated to `targetLanguage`.
    func translated(to targetLanguage: String) -> Transcription {
        var copy = self
        let newSegments = segments?.map { seg in
            var s = seg
            s.text = seg.translations?[targetLanguage] ?? seg.text
            s.words = nil
            return s
        }
        copy.segments = newSegments
        copy.text = fullTextTranslations?[targetLanguage] ?? newSegments?.map(\.text).joined(separator: "\n") ?? self.text
        copy.language = targetLanguage
        return copy
    }
}
