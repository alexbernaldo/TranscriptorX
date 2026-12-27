import SwiftUI
import Combine
import AVFoundation

/// Recording flow (spec 6.7–6.9): popover configuration, start/stop, floating panel and
/// hand-off of the recorded file to the queue. The capture itself is `SystemAudioRecorder`.
///
/// Real capabilities (validated against the code, spec 12.1 #3–#4): one source at a time
/// (microphone or system audio). While recording, `LiveTranscription` shows Nemotron's text. When it stops, the document has
/// that text, and can make it again from the document, with more detail.
@MainActor
final class RecordingController: ObservableObject {
    static let shared = RecordingController()

    enum Phase: Equatable {
        case idle
        case starting
        case recording
        /// The sound stops, and the user says what to do with it.
        case paused
        case processing
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published private(set) var lastJobId: UUID?
    /// Settings used for the transcription of the recording (popover compact row).
    @Published var presetId: String = UserDefaults.standard.string(forKey: "recording.preset") ?? QuickSettingsModel.defaultPresetId {
        didSet { UserDefaults.standard.set(presetId, forKey: "recording.preset") }
    }

    /// What the user writes while it records. It is saved as it is written, in case the app closes.
    @Published var notes: String = UserDefaults.standard.string(forKey: "recording.notes") ?? "" {
        didSet { UserDefaults.standard.set(notes, forKey: "recording.notes") }
    }

    /// How many people speak in the next recording, when the user knows it.
    @Published var speakerCount: Int?
    /// The moments that the user has marked in this one.
    @Published private(set) var marks: [TimeInterval] = []
    private var event: MeetingCalendar.Event?
    private var callTitle: String?

    func mark() {
        guard phase == .recording else { return }
        marks.append(elapsed)
        LiveTranscription.shared.marks = marks
        AccessibilityAnnouncer.announce(TXL.t("recording.mark.done", "Momento marcado"))
    }

    private func takeDetails() -> RecordingDetails {
        defer { (event, callTitle, marks) = (nil, nil, []) }
        return RecordingDetails(title: event?.title ?? callTitle, guests: event?.guests ?? [], marks: marks)
    }

    /// The notes, for the document of the recording.
    func takeNotes() -> String? {
        defer { notes = "" }
        return notes.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    }

    let recorder = SystemAudioRecorder.shared
    private var cancellables = Set<AnyCancellable>()

    /// The user configured sources once: a click on the button body starts recording directly.
    var isConfigured: Bool {
        get { UserDefaults.standard.bool(forKey: "recording.configured") }
        set { UserDefaults.standard.set(newValue, forKey: "recording.configured"); objectWillChange.send() }
    }

    var isRecording: Bool { phase == .recording || phase == .paused }
    var isActive: Bool { isRecording || phase == .starting || phase == .processing }
    var elapsed: TimeInterval { recorder.recordingDuration }
    var usesMicrophone: Bool { recorder.selectedSource != .system }
    var sourceTitle: String {
        guard recorder.selectedSource != .microphone, let app = recorder.soundSource else { return recorder.selectedSource.displayName }
        return recorder.selectedSource == .meeting ? TXL.f("record.source.meeting.app", "%@ y micrófono", app.name) : app.name
    }

    private init() {
        recorder.$recordingState
            .receive(on: RunLoop.main)
            .sink { [weak self] state in self?.recorderStateChanged(state) }
            .store(in: &cancellables)
    }

    // MARK: Entry points

    /// Botón «Grabar»: siempre abre las opciones (fuente, modelo, preset). Con `quick` (atajo global)
    /// empieza directamente si ya se configuró una vez.
    func primaryAction(quick: Bool = false) {
        if isActive {
            stop()
        } else if quick && isConfigured && permissionState(for: recorder.selectedSource) != .notDetermined {
            start()
        } else {
            WorkspaceState.shared.showRecordPopover = true
        }
    }

    enum PermissionState { case granted, notDetermined, denied }

    func permissionState(for source: SystemAudioRecorder.AudioSource) -> PermissionState {
        switch source {
        case .microphone:
            switch recorder.microphoneAuthorization {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }
        case .system:
            if recorder.hasScreenCapturePermission { return .granted }
            return UserDefaults.standard.bool(forKey: "recording.screenPermissionAsked") ? .denied : .notDetermined
        case .meeting:
            let mic = permissionState(for: .microphone)
            let sys = permissionState(for: .system)
            if mic == .denied || sys == .denied { return .denied }
            if mic == .granted && sys == .granted { return .granted }
            return .notDetermined
        }
    }

    /// «Permitir…»: lets macOS show its own dialog.
    func requestPermission(for source: SystemAudioRecorder.AudioSource) async {
        let previous = recorder.selectedSource
        recorder.selectedSource = source
        if source == .system || source == .meeting { UserDefaults.standard.set(true, forKey: "recording.screenPermissionAsked") }
        await recorder.requestPermission()
        recorder.selectedSource = previous
        recorder.refreshPermissionStatusPassively()
        objectWillChange.send()
    }

    func openPrivacySettings(for source: SystemAudioRecorder.AudioSource) {
        let anchor: String
        switch source {
        case .microphone:
            anchor = "Privacy_Microphone"
        case .system:
            anchor = "Privacy_ScreenCapture"
        case .meeting:
            if recorder.microphoneAuthorization != .authorized {
                anchor = "Privacy_Microphone"
            } else {
                anchor = "Privacy_ScreenCapture"
            }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Start / stop

    func start() {
        guard !isActive else { return }
        WorkspaceState.shared.showRecordPopover = false
        isConfigured = true
        phase = .starting
        notes = ""
        (marks, event) = ([], nil)
        callTitle = MeetingWatcherService.shared.meetingState.currentSuggestedTitle
        if recorder.selectedSource == .system || recorder.selectedSource == .meeting {
            UserDefaults.standard.set(true, forKey: "recording.screenPermissionAsked")
        }
        // At once, so that the click is seen: the capture takes a moment.
        WorkspaceState.shared.route = .live
        FloatingRecordingPanelController.shared.recordingStarts()
        // Before the sound, to keep what is said while its model loads.
        LiveTranscription.shared.start(
            language: QuickSettingsModel.settings(forPreset: presetId).language, isMeeting: recorder.selectedSource == .meeting)
        Task {
            await recorder.startRecording { [self] in
                phase = .recording
                FloatingRecordingPanelController.shared.update()
                AccessibilityAnnouncer.announce(TXL.t("recording.announce.started", "Grabación iniciada"))
                if recorder.selectedSource == .meeting || callTitle != nil { Task { event = await MeetingCalendar.current() } }
            }
            // It can fail after it begins, when the sound of the Mac does not arrive.
            guard !recorder.isRecording, phase == .starting || phase == .recording else { return }
            LiveTranscription.shared.stop()
            phase = .failed(recorder.errorMessage ?? TXL.t("recording.error.start", "No se pudo empezar a grabar"))
            FloatingRecordingPanelController.shared.update()
        }
    }

    func pause() {
        guard phase == .recording else { return }
        recorder.pauseRecording()
        phase = .paused
        AccessibilityAnnouncer.announce(TXL.t("recording.announce.paused", "Grabación en pausa"))
        FloatingRecordingPanelController.shared.update()
    }

    func resume() {
        guard phase == .paused else { return }
        recorder.resumeRecording()
        phase = .recording
        FloatingRecordingPanelController.shared.update()
    }

    /// The document has the text that has been written while it recorded, as it is.
    func stop() {
        guard isRecording else { return }
        phase = .processing
        AccessibilityAnnouncer.announce(TXL.t("recording.announce.stopped", "Grabación detenida, procesando"))
        FloatingRecordingPanelController.shared.update()
        // Nothing more is recorded while the last words are written.
        recorder.pauseRecording()
        Task {
            let live = await LiveTranscription.shared.finish()
            if let url = await recorder.stopRecording() {
                save(url, with: live)
                phase = .idle
            } else {
                phase = .failed(recorder.errorMessage ?? TXL.t("recording.error.interrupted", "La grabación se ha interrumpido"))
            }
            FloatingRecordingPanelController.shared.update()
        }
    }

    static func settings(forPreset id: String) -> TranscriptionSettings {
        var settings = QuickSettingsModel.settings(forPreset: id)
        // Sin preset, la grabación usa su propio modelo (Ajustes › Modelos › Grabación).
        if !QuickSettingsModel.presetIds.contains(id), case .model(let model) = TaskModelPreferences.shared.assignment(for: .recording) {
            settings.selectedModelId = model
        }
        return settings
    }

    private func save(_ url: URL, with live: LiveText?) {
        var settings = Self.settings(forPreset: presetId)
        settings.notes = takeNotes()
        settings.recording = takeDetails()
        settings.speakerCount = speakerCount
        if speakerCount != nil { settings.enableDiarization = true }
        speakerCount = nil
        // Several people can speak at each side.
        if recorder.selectedSource == .meeting { settings.enableDiarization = true }
        let name = TXL.f("recording.fileName", "Grabación %@", TXFormat.longDateTime(Date()))
        let isWatched = WorkspaceState.shared.route == .live
        if let live, !settings.translate {
            let id = JobManager.shared.keep(recording: url, name: name, duration: recorder.recordingDuration, settings: settings, live: live)
            if isWatched { WorkspaceState.shared.open(document: id) }
        } else {
            // There is no live text to keep: its model is missing or does not know the language, or the preset translates.
            let id = JobManager.shared.enqueue(
                fileURL: url, fileName: name, fileDuration: recorder.recordingDuration,
                settings: settings, source: .recording(microphone: usesMicrophone),
                presetName: QuickSettingsModel.presetTitle(presetId), userInitiated: true)
            lastJobId = id
            if isWatched { WorkspaceState.shared.open(job: id) }
        }
    }

    /// Quit confirmation: stop and keep what was recorded.
    func stopForQuit() async {
        guard isRecording else { return }
        LiveTranscription.shared.stop()
        _ = await recorder.stopRecording()
    }

    func dismissError() {
        if case .failed = phase { phase = .idle }
        FloatingRecordingPanelController.shared.update()
    }

    private func recorderStateChanged(_ state: RecordingState) {
        if case .failed(let error) = state, isRecording {
            LiveTranscription.shared.stop()
            phase = .failed(error.userMessage)
            FloatingRecordingPanelController.shared.update()
        }
    }
}

// MARK: - Texto en vivo (Nemotron)

/// Texto de Nemotron mientras se graba: lo muestran la vista En vivo y los subtítulos en pantalla.
/// Al terminar es el texto del documento, que se puede mejorar desde allí.
struct LiveText {
    let segments: [TranscriptionSegment]
    let modelId: String
    /// By number of speaker, when the microphone and the Mac are heard apart; nil when they are not.
    var names: [String: String]?
}

@MainActor
final class LiveTranscription: ObservableObject {
    static let shared = LiveTranscription()

    enum State: Equatable {
        case off
        case loading
        case running
        /// El modelo en vivo para este idioma no está descargado (la vista ofrece «Descargar»).
        case needsDownload(modelId: String)
        /// Ningún modelo en vivo admite el idioma, o no hay Apple Silicon.
        case unavailable(String)
        case failed(String)
    }

    @Published private(set) var state: State = .off
    @Published private(set) var text = ""
    /// The same by turns, with one for each voice and the stars of the marked moments.
    @Published private(set) var turns: [LiveTurns.Turn] = []
    /// The names of the speakers that are known: who is at the microphone.
    @Published private(set) var names: [String: String] = [:]
    @Published private(set) var modelId: String?

    /// What is heard at the same time. Alone, there is no `system`.
    private struct Sound {
        let microphone: AVAudioPCMBuffer
        var system: AVAudioPCMBuffer?
    }

    private var continuation: AsyncStream<Sound>.Continuation?
    private var lastCaption = ""
    private var conversation = LiveConversation(voices: 1)
    private var session: Task<Void, Never>?

    /// The moments that the user has marked, in seconds of the recording.
    var marks: [TimeInterval] = [] {
        didSet { if marks != oldValue { Task { await show() } } }
    }

    /// Modelo en vivo para un idioma según Ajustes › Modelos › Subtítulos en vivo.
    static func resolution(language: String) -> ModelResolution {
        TaskModelPreferences.shared.resolve(task: .liveCaptions, currentLanguage: language, translate: false)
    }

    func start(language: String, isMeeting: Bool = false) {
        stop()
        text = ""
        (turns, names, marks) = ([], [:], [])
        lastCaption = ""
        let r = Self.resolution(language: language)
        guard let model = r.model else {
            modelId = r.needsDownload?.id
            if let need = r.needsDownload {
                state = .needsDownload(modelId: need.id)
            } else {
                state = .unavailable(TXL.t("live.text.unavailable", "No hay texto en vivo para este idioma. El texto aparecerá al detener la grabación."))
            }
            return
        }
        modelId = model.id
        state = .loading
        let chunk = ModelEngineSettings.nemotronChunkMs(for: model.id)
        let (stream, continuation) = AsyncStream<Sound>.makeStream()
        self.continuation = continuation
        // From the first word: it waits in the stream until the model is ready.
        if isMeeting {
            SystemAudioRecorder.shared.liveVoicesTap = { microphone, system in
                guard let own = AVAudioPCMBuffer.speech(microphone), let others = AVAudioPCMBuffer.speech(system) else { return }
                continuation.yield(Sound(microphone: own, system: others))
            }
        } else {
            SystemAudioRecorder.shared.liveAudioTap = { buffer in continuation.yield(Sound(microphone: buffer)) }
        }
        let conversation = LiveConversation(voices: isMeeting ? 2 : 1)
        self.conversation = conversation
        session = Task { [weak self] in
            let engine = NemotronStreamingEngine.shared
            do {
                let voices = try await engine.startLiveSession(modelId: model.id, language: language, chunkMs: chunk, voices: isMeeting ? 2 : 1)
                guard let self, self.continuation != nil else { _ = await engine.endLiveSession(); return }
                guard !isMeeting || voices == 2 else { throw NemotronStreamingEngine.NemotronError.unsupportedModel(model.id) }
                self.state = .running
                let tellsVoices = await LiveSpeakers.shared.start(tracks: isMeeting ? 2 : 1)
                var seconds: TimeInterval = 0, shownAt = Date.distantPast, cost: TimeInterval = 0, isNew = false
                for await sound in stream {
                    seconds += Double(sound.microphone.frameLength) / sound.microphone.format.sampleRate
                    for (voice, buffer) in [sound.microphone, sound.system].compactMap({ $0 }).enumerated() {
                        if await conversation.update(voice, with: try await engine.feed(buffer, voice: voice), at: seconds) { isNew = true }
                    }
                    if tellsVoices {
                        await conversation.speak(await LiveSpeakers.shared.hear([sound.microphone, sound.system].compactMap { $0?.toFloatArray() }))
                    }
                    // A long meeting takes longer to put in order, and then it is done less often.
                    guard isNew, Date().timeIntervalSince(shownAt) >= max(0.3, 10 * cost) else { continue }
                    let start = Date()
                    await self.show()
                    (shownAt, cost, isNew) = (Date(), Date().timeIntervalSince(start), false)
                }
                if tellsVoices { await conversation.speak(await LiveSpeakers.shared.finish()) }
                await LiveSpeakers.shared.stop()
                for (voice, said) in await engine.endLiveSession().enumerated() where !said.text.isEmpty {
                    _ = await conversation.update(voice, with: said, at: seconds)
                }
                await self.show()
                if self.state == .running { self.state = .off }
            } catch {
                SystemAudioRecorder.shared.stopLive()
                _ = await engine.endLiveSession()
                await LiveSpeakers.shared.stop()
                AppLogger.shared.logError(error, context: "Live transcription", category: .recording)
                self?.state = .failed(error.localizedDescription)
            }
        }
    }

    /// The whole text, when what is still in the stream has been heard.
    func finish() async -> LiveText? {
        SystemAudioRecorder.shared.stopLive()
        continuation?.finish()
        await session?.value
        (continuation, session) = (nil, nil)
        let snapshot = await conversation.snapshot(marks: marks), segments = snapshot.segments
        guard state == .off, let modelId, !segments.isEmpty else {
            AppLogger.shared.log("No live text to keep: \(state)", level: .warning, category: .recording)
            return nil
        }
        AppLogger.shared.log("Live text kept: \(segments.count) segments, \(marks.count) marks", category: .recording)
        return LiveText(segments: segments, modelId: modelId, names: snapshot.names)
    }

    /// Deja de recibir audio; el texto ya mostrado se queda hasta la próxima grabación.
    func stop() {
        SystemAudioRecorder.shared.stopLive()
        continuation?.finish()
        continuation = nil
        if state == .loading || state == .running { state = .off }
    }

    private func show() async {
        let snapshot = await conversation.snapshot(marks: marks)
        if (snapshot.names ?? [:]) != names { names = snapshot.names ?? [:] }
        guard snapshot.turns != turns else { return }
        turns = snapshot.turns
        text = turns.map(\.text).joined(separator: " ")
        let caption = Self.lastSentence(of: turns.last?.text ?? "")
        if !caption.isEmpty, caption != lastCaption {
            lastCaption = caption
            LiveCaptionCenter.shared.showLive(caption)
        }
    }

    /// Última frase (o las últimas ~14 palabras) para la cápsula de subtítulos.
    static func lastSentence(of text: String) -> String {
        let body = text.trimmingCharacters(in: CharacterSet(charactersIn: " .?!"))
        let start = body.lastIndex(where: { ".?!".contains($0) }).map { body.index(after: $0) } ?? body.startIndex
        let words = body[start...].split(separator: " ")
        return words.suffix(14).joined(separator: " ")
    }
}
