import AppKit
import Carbon
import Combine
import CoreGraphics
import ApplicationServices
import AVFoundation

/// #13 — Dictation, modelled on Handy: a global shortcut records the microphone, whisper
/// transcribes it directly (no queue, not saved in the history: a dictation is ephemeral)
/// and the text goes into the app in use.
///
/// The shortcut is held to dictate and released to paste, or tapped to start and tapped
/// again to paste (`DictationPreferences.Activation`). Esc cancels while dictating.
@MainActor
final class DictationManager: ObservableObject {
    static let shared = DictationManager()

    @Published var isEnabled: Bool = UserDefaults.standard.bool(forKey: "dictationEnabled") {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "dictationEnabled")
            if isEnabled {
                registerHotKey()
            } else {
                unregisterHotKey()
                if isDictating { cancel() }
            }
            DictationReadiness.shared.refresh()
        }
    }
    @Published var isDictating = false
    @Published var statusText: String = ""
    /// The shortcut in use (Ajustes shows it and the recorder changes it).
    @Published private(set) var shortcut = DictationShortcut.current
    /// The shortcut could not be registered (another app owns it).
    @Published private(set) var shortcutConflict = false
    /// Text of the last dictation, for «Copiar último dictado». Only in memory.
    @Published private(set) var lastText: String?

    /// What the overlay shows (spec 6.23).
    enum Phase: Equatable {
        case idle
        /// The shortcut was heard and the microphone is opening (Handy's «arming»).
        case arming
        case listening
        case transcribing
        case pasted
        case cancelled
        case noAccessibility
        case noMicrophone
        case unavailable(String)
        /// The user has fixed these words in what was pasted.
        case suggestion([String])
    }
    @Published var phase: Phase = .idle
    private var hideTask: Task<Void, Never>?

    /// The shortcut is being held for a hold-to-dictate (overlay hint «Suelta para pegar»).
    @Published private(set) var isHolding = false

    private func show(_ newPhase: Phase, hideAfter seconds: Double? = nil) {
        phase = newPhase
        hideTask?.cancel()
        DictationOverlayController.shared.show()
        if let seconds {
            hideTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.phase = .idle
                DictationOverlayController.shared.hide()
            }
        }
    }

    /// Asks whether to save the words that the user has just fixed in another app.
    func offer(_ terms: [String]) {
        guard phase == .idle, !isDictating else { return }
        VocabularySuggestions.noteOffer(of: terms)
        show(.suggestion(terms), hideAfter: 8)
    }

    func answer(_ terms: [String], saves: Bool) {
        guard saves else { return hideOverlay() }
        VocabularySuggestions.save(terms)
        statusText = localized("Guardado", "Saved")
        show(.pasted, hideAfter: 1)
    }

    private func hideOverlay() {
        hideTask?.cancel()
        phase = .idle
        DictationOverlayController.shared.hide()
    }

    private func localized(_ spanish: String, _ english: String) -> String {
        UserDefaults.standard.string(forKey: "app_ui_language") == "es" ? spanish : english
    }

    // MARK: - Hotkeys

    private var hotKeyRef: EventHotKeyRef?
    private var cancelHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private static let hotKeySignature = OSType(0x44494354) // 'DICT'
    private static let dictateID: UInt32 = 1
    private static let cancelID: UInt32 = 2
    private static let editID: UInt32 = 3
    private var editHotKeyRef: EventHotKeyRef?
    /// What the user wants to change with this dictation.
    private var selection: SelectedText?

    /// Saves and registers a new shortcut; false (and the old one back) when it is taken.
    @discardableResult
    func setShortcut(_ new: DictationShortcut) -> Bool {
        let old = shortcut
        shortcut = new
        DictationShortcut.current = new
        guard isEnabled else { return true }
        registerHotKey()
        if shortcutConflict {
            shortcut = old
            DictationShortcut.current = old
            registerHotKey()
            return false
        }
        return true
    }

    func registerHotKey() {
        unregisterHotKey()
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: Self.hotKeySignature, id: Self.dictateID)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        shortcutConflict = status != noErr
        if SelectionEditor.isOn, let edit = shortcut.forEditing {
            RegisterEventHotKey(edit.keyCode, edit.modifiers, EventHotKeyID(signature: Self.hotKeySignature, id: Self.editID),
                                GetApplicationEventTarget(), 0, &editHotKeyRef)
        }
        if status != noErr {
            AppLogger.shared.log("Failed to register dictation hotkey: \(status)", level: .error, category: .app)
        } else {
            AppLogger.shared.log("Dictation hotkey registered: \(shortcut.displayName)", category: .app)
        }
    }

    func unregisterHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let editHotKeyRef {
            UnregisterEventHotKey(editHotKeyRef)
            self.editHotKeyRef = nil
        }
        unregisterCancelKey()
    }

    /// Releases the shortcut while the recorder in Ajustes listens for a new one.
    func suspendHotKey() { unregisterHotKey() }
    func resumeHotKey() { if isEnabled { registerHotKey() } }

    /// Esc is only taken while dictating, so it keeps working everywhere else.
    private func registerCancelKey() {
        guard cancelHotKeyRef == nil else { return }
        let id = EventHotKeyID(signature: Self.hotKeySignature, id: Self.cancelID)
        RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &cancelHotKeyRef)
    }

    private func unregisterCancelKey() {
        if let cancelHotKeyRef {
            UnregisterEventHotKey(cancelHotKeyRef)
            self.cancelHotKeyRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return noErr }
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                let manager = Unmanaged<DictationManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    if id.id == DictationManager.cancelID {
                        if pressed { manager.cancel() }
                    } else if pressed {
                        manager.shortcutPressed(edits: id.id == DictationManager.editID)
                    } else {
                        manager.shortcutReleased()
                    }
                }
                return noErr
            },
            specs.count, &specs,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
    }

    /// Prompt de Accessibility SOLO desde Ajustes (la app ya está en primer
    /// plano al pulsar el toggle — nunca roba foco desde el atajo global).
    func promptAccessibilityIfNeeded() {
        guard !AXIsProcessTrusted() else { return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: - Shortcut → flow

    private var pressedAt: Date?
    /// When the microphone actually finished opening and entered `.listening`.
    private var listeningStartedAt: Date?
    /// The press that started this dictation (its release decides hold vs tap).
    private var startedByPress = false

    private func shortcutPressed(edits: Bool) {
        pressedAt = Date()
        if isDictating {
            // Second press of a tap-started dictation: paste.
            finish()
        } else if isStarting {
            // Pressed again while the microphone was still opening: cancel.
            cancel()
        } else {
            startedByPress = true
            Task { edits ? await startEditing() : await startDictation() }
        }
    }

    private func shortcutReleased() {
        defer { pressedAt = nil; startedByPress = false; isHolding = false }
        guard startedByPress, pressedAt != nil else { return }
        switch DictationPreferences.activation {
        case .toggle:
            return
        case .hold:
            if isStarting {
                cancel()
            } else {
                finish()
            }
        case .automatic:
            // Only treat the release as hold-to-dictate if the key was kept held after
            // the microphone finished opening (.listening). Releasing while the sound
            // plays / the mic opens (.arming) or right as .listening appears is a tap
            // to start dictation.
            guard isDictating, let listeningStartedAt else { return }
            let heldWhileListening = Date().timeIntervalSince(listeningStartedAt)
            if heldWhileListening >= DictationPreferences.holdThreshold {
                finish()
            }
        }
    }

    /// The next words are what to do with the text that is selected.
    private func startEditing() async {
        guard AXIsProcessTrusted() else { return show(.noAccessibility, hideAfter: 6) }
        let ai = AIController.shared
        guard !ai.needsPermission, await ai.readyClient() != nil else {
            return show(.unavailable(TXL.t("edit.noAI", "Editar por voz necesita una IA. Elígela en Ajustes › IA.")), hideAfter: 4)
        }
        guard let selected = await SelectedText.read() else {
            return show(.unavailable(TXL.t("edit.noSelection", "Selecciona antes el texto que quieres cambiar")), hideAfter: 3)
        }
        // Released while the selection was read: nobody would stop it.
        guard DictationPreferences.activation != .hold || pressedAt != nil else { return }
        AppleFoundationClient.prepare()
        await startDictation(editing: selected)
    }

    private func edit(_ selected: SelectedText, as instruction: String) async {
        do {
            guard let client = await AIController.shared.readyClient() else { throw SelectionEditor.Failure.noAnswer }
            let text = try await SelectionEditor.edit(selected.text, as: instruction, with: client)
            guard !discardTranscription else { return }
            lastText = text
            // In another app it would replace something else.
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == selected.app {
                await DictationInserter.replaceSelection(with: text)
                statusText = DictationPreferences.insertion == .copyOnly ? localized("Copiado", "Copied") : TXL.t("edit.done", "Cambiado")
            } else {
                DictationInserter.copy(text)
                statusText = localized("Copiado", "Copied")
            }
            show(.pasted, hideAfter: 0.8)
            AccessibilityAnnouncer.announce(statusText)
        } catch SelectionEditor.Failure.tooLong {
            show(.unavailable(TXL.t("edit.tooLong", "El texto seleccionado es demasiado largo")), hideAfter: 4)
        } catch {
            show(.unavailable(TXL.t("edit.failed", "La IA no ha contestado. El texto sigue igual.")), hideAfter: 4)
        }
    }

    /// Menu bar and the overlay button: start, or stop and paste.
    func toggleDictation() {
        if isDictating {
            finish()
        } else if isStarting {
            cancel()
        } else {
            Task { await startDictation() }
        }
    }

    /// Stops and pastes (or cancels if the recording has not started yet).
    func finish() {
        if isStarting { pendingCancel = true; return }
        guard isDictating else { return }
        finishedAt = Date()
        Task { await stopAndTranscribe(discard: false) }
    }

    /// Esc, the ✕ in the capsule, the menu bar or turning dictation off: nothing is pasted.
    func cancel() {
        if isStarting { pendingCancel = true; return }
        if phase == .transcribing {
            // whisper finishes on its own; its text is simply not pasted.
            discardTranscription = true
            unregisterCancelKey()
            show(.cancelled, hideAfter: 0.8)
            Task { await playFeedback(.cancel) }
            return
        }
        guard isDictating else { return }
        Task { await stopAndTranscribe(discard: true) }
    }

    private var discardTranscription = false
    /// When the user stopped speaking, to log how long the text takes.
    private var finishedAt = Date()

    func copyLastDictation() {
        guard let lastText else { return }
        DictationInserter.copy(lastText)
    }

    // MARK: - Flow

    private var isStarting = false
    private var pendingCancel = false
    private var previousSource: SystemAudioRecorder.AudioSource?
    private var previousMicrophone: SystemAudioRecorder.AudioDevice??

    private func startDictation(editing selected: SelectedText? = nil) async {
        guard !isDictating, !isStarting else { return }
        selection = selected
        isStarting = true
        listeningStartedAt = nil
        pendingCancel = false
        defer { isStarting = false }

        // Without Accessibility the text could not be pasted: nothing is recorded, nothing is lost.
        guard AXIsProcessTrusted() || DictationPreferences.insertion == .copyOnly else {
            statusText = localized("Necesito permiso para pegar", "I need permission to paste")
            show(.noAccessibility, hideAfter: 6)
            AppLogger.shared.log("Dictation blocked: accessibility not trusted", category: .app)
            return
        }
        // Microphone permission is requested on the first dictation (spec 8.5).
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                show(.noMicrophone, hideAfter: 6); return
            }
        case .denied, .restricted:
            show(.noMicrophone, hideAfter: 6); return
        default:
            break
        }
        // v1: one transcriber at a time; a recording also uses the capture engine.
        guard !JobManager.shared.isProcessing else {
            statusText = localized("La cola de transcripción está ocupada", "The transcription queue is busy")
            show(.unavailable(statusText), hideAfter: 3)
            return
        }
        guard !recorder.isRecording else {
            statusText = localized("Hay una grabación en curso", "A recording is in progress")
            show(.unavailable(statusText), hideAfter: 3)
            return
        }

        // Sin modelo, se descarga el del dictado (Turbo o el de Automático) y se avisa; no se graba en vano.
        let dictationModel = DictationPreferences.transcriptionSettings().selectedModelId
        if !TranscriptionService.shared.isModelDownloaded(dictationModel) {
            ModelDownloadCenter.shared.download(dictationModel)
            let name = ModelCatalog.descriptor(id: dictationModel)?.displayName ?? dictationModel
            statusText = localized("Descargando \(name)… vuelve a dictar al terminar", "Downloading \(name)… dictate again when it finishes")
            show(.unavailable(statusText), hideAfter: 5)
            AppLogger.shared.log("Dictation: model \(dictationModel) missing, download started", category: .app)
            return
        }

        // If the model is not in memory, it loads while the user speaks.
        Task(priority: .userInitiated) { await DictationReadiness.shared.prepare(dictationModel) }

        if selected == nil, DictationStyle.current?.instructions != nil { AppleFoundationClient.prepare() }

        DictationCorrectionWatcher.shared.stop()
        show(.arming)
        previousSource = recorder.selectedSource
        recorder.selectedSource = .microphone
        selectDictationMicrophone()
        // The start sound plays before the microphone opens so it is not transcribed.
        await playFeedback(.start)
        if DictationPreferences.muteWhileRecording { SystemOutputMute.mute() }
        await recorder.startRecording()
        guard recorder.isRecording else {
            SystemOutputMute.restore()
            statusText = recorder.errorMessage
                ?? localized("No se pudo iniciar la grabación", "Could not start recording")
            show(.unavailable(statusText), hideAfter: 4)
            restoreRecorder()
            return
        }

        statusText = localized("Escuchando…", "Listening…")
        isDictating = true
        listeningStartedAt = Date()
        isHolding = startedByPress && DictationPreferences.activation != .toggle
        registerCancelKey()
        show(.listening)
        AccessibilityAnnouncer.announce(localized("Escuchando", "Listening"))
        AppLogger.shared.log("Dictation started", category: .app)

        // An Esc or hold-release that arrived while the microphone was opening.
        if pendingCancel {
            await stopAndTranscribe(discard: true)
        }
    }

    /// The microphone chosen in Ajustes › Dictado (or the current system default when empty).
    private func selectDictationMicrophone() {
        recorder.refreshMicrophoneList()
        let name = DictationPreferences.microphone
        let target: SystemAudioRecorder.AudioDevice?
        if name.isEmpty {
            target = recorder.availableMicrophones.first(where: { $0.isDefault })
                ?? recorder.availableMicrophones.first
        } else {
            target = recorder.availableMicrophones.first(where: { $0.name == name })
        }
        guard let device = target else { return }
        previousMicrophone = .some(recorder.selectedMicrophone)
        recorder.selectedMicrophone = device
    }

    private func restoreRecorder() {
        if let previousSource { recorder.selectedSource = previousSource }
        if let previousMicrophone { recorder.selectedMicrophone = previousMicrophone }
        previousSource = nil
        previousMicrophone = nil
    }

    private func stopAndTranscribe(discard: Bool) async {
        guard isDictating else { return }
        isDictating = false
        isHolding = false
        listeningStartedAt = nil
        unregisterCancelKey()
        let url = await recorder.stopRecording()
        SystemOutputMute.restore()
        restoreRecorder()

        guard !discard, let url else {
            if let url { try? FileManager.default.removeItem(at: url) }
            await playFeedback(.cancel)
            statusText = localized("Cancelado", "Cancelled")
            show(.cancelled, hideAfter: 0.8)
            AppLogger.shared.log("Dictation cancelled", category: .app)
            return
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard fileSize > 4096 else {
            try? FileManager.default.removeItem(at: url)
            await playFeedback(.cancel)
            statusText = localized("No se ha oído nada", "Nothing was heard")
            show(.unavailable(statusText), hideAfter: 1.5)
            AppLogger.shared.log("Dictation produced empty audio (\(fileSize) bytes)", category: .app)
            return
        }

        await playFeedback(.stop)
        statusText = localized("Transcribiendo…", "Transcribing…")
        discardTranscription = false
        // Esc keeps working while whisper runs, as in Handy.
        registerCancelKey()
        show(.transcribing)
        defer { unregisterCancelKey() }

        do {
            let style = selection == nil ? DictationStyle.current : nil
            var settings = DictationPreferences.transcriptionSettings()
            if style == .verbatim { settings.transcriptStyle = .literal }
            let audioSeconds = Double(fileSize) / Double(2 * AudioLoader.speechSampleRate)
            let engine = ModelCatalog.descriptor(id: settings.selectedModelId)?.engine
            // Cohere needs the language named in very short audio.
            if engine == .cohere, settings.language == "auto", audioSeconds < 4, let last = DictationPreferences.lastLanguage {
                settings.language = last
            }
            let result = try await TranscriptionService.shared.transcribe(
                file: url,
                modelId: settings.selectedModelId,
                settings: settings,
                onProgress: { _ in }
            )
            var text = DictationText.clean(result.plainText, language: settings.language,
                                           removeFillers: DictationPreferences.removeFillers && style != .verbatim,
                                           spokenPunctuation: DictationPreferences.spokenPunctuation)
            if discardTranscription {
                AppLogger.shared.log("Dictation discarded after transcription", category: .app)
            } else if text.isEmpty {
                AppLogger.shared.log("Dictation produced empty text", category: .app)
                statusText = localized("No se ha oído nada", "Nothing was heard")
                show(.unavailable(statusText), hideAfter: 1.5)
            } else if let selection {
                await edit(selection, as: text)
            } else {
                let cleanedText = text
                if let style {
                    text = await style.write(cleanedText, with: style.instructions == nil ? nil : await AIController.shared.readyClient())
                } else if DictationPreferences.polishWithAI {
                    text = await DictationPolisher.polish(cleanedText, language: settings.language)
                }
                guard !discardTranscription else {
                    AppLogger.shared.log("Dictation discarded after polishing", category: .app)
                    return
                }
                if DictationPreferences.trailingSpace { text += " " }
                lastText = text
                let milliseconds = Int(Date().timeIntervalSince(finishedAt) * 1000)
                AppLogger.shared.log("Dictation ready in \(milliseconds) ms (\(settings.selectedModelId), \(Int(audioSeconds)) s of audio)", category: .app)
                if cleanedText.split(separator: " ").count >= 4, let spoken = ParakeetEngine.detectLanguage(of: cleanedText) {
                    DictationPreferences.lastLanguage = spoken
                }
                await DictationInserter.insert(text)
                if DictationPreferences.insertion != .copyOnly, DictationPreferences.autoSubmit == .off {
                    DictationCorrectionWatcher.shared.watch(text, language: settings.language)
                }
                DictationHistoryStore.shared.add(
                    DictationEntry(
                        date: Date(),
                        text: text,
                        rawText: cleanedText,
                        appName: NSWorkspace.shared.frontmostApplication?.localizedName,
                        language: settings.language
                    )
                )
                UserDefaults.standard.set(true, forKey: "dictation.firstDone")
                statusText = DictationPreferences.insertion == .copyOnly ? localized("Copiado", "Copied") : localized("Pegado", "Pasted")
                show(.pasted, hideAfter: 0.6)
                AccessibilityAnnouncer.announce(statusText)
                AppLogger.shared.log("Dictation inserted (\(text.count) chars)", category: .app)
            }
        } catch where discardTranscription {
            AppLogger.shared.log("Dictation discarded", category: .app)
        } catch {
            statusText = error.localizedDescription
            show(.unavailable(statusText), hideAfter: 4)
            AppLogger.shared.logError(error, context: "Dictation transcription", category: .app)
        }
        // El audio del dictado es efímero: se descarta siempre.
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Sounds

    enum Feedback { case start, stop, cancel }

    /// System sounds, like the rest of macOS. The start sound is awaited so the
    /// microphone does not pick it up.
    private func playFeedback(_ kind: Feedback) async {
        guard DictationPreferences.sounds else { return }
        let name: NSSound.Name
        switch kind {
        case .start: name = "Tink"
        case .stop: name = "Pop"
        case .cancel: name = "Funk"
        }
        guard let sound = NSSound(named: name)?.copy() as? NSSound else { return }
        sound.volume = DictationPreferences.soundVolume
        sound.play()
        if kind == .start {
            try? await Task.sleep(nanoseconds: UInt64(min(sound.duration, 0.4) * 1_000_000_000))
        }
    }

    static func previewSound() {
        guard let sound = NSSound(named: "Tink")?.copy() as? NSSound else { return }
        sound.volume = DictationPreferences.soundVolume
        sound.play()
    }

    private let recorder = SystemAudioRecorder.shared
}
