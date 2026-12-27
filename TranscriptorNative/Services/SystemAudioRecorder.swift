import Foundation
import ScreenCaptureKit
import AVFoundation
import Combine
import CoreAudio

/// What changes all the time while it records. It is apart so that only the clock and the level are drawn again,
/// and not the window, the menus and the rest of what follows the recorder.
@MainActor
final class RecordingMeter: ObservableObject {
    /// From 0 to 1, some 15 times a second. Not published: who shows the time would be drawn with each change of the level.
    let level = CurrentValueSubject<Float, Never>(0)
    @Published private(set) var seconds: TimeInterval = 0

    fileprivate func show(seconds newValue: TimeInterval) {
        if seconds != newValue { seconds = newValue }
    }
}

/// Records system audio using ScreenCaptureKit (macOS 13+)
/// No external drivers needed - captures any audio playing on the Mac
/// Integrates with RecoveryManager for crash-proof recordings
/// Supports microphone selection and optimized 16kHz mono output for Whisper
@MainActor
class SystemAudioRecorder: NSObject, ObservableObject {
    
    /// Instancia compartida: el panel flotante, el banner de reunión (#7)
    /// y el menú de barra (#10) deben ver el mismo estado de grabación.
    static let shared = SystemAudioRecorder()
    
    // MARK: - Published State
    
    @Published var isRecording = false
    @Published var isPaused = false
    let meter = RecordingMeter()
    var recordingDuration: TimeInterval = 0 {
        didSet { meter.show(seconds: recordingDuration.rounded(.down)) }
    }
    @Published var errorMessage: String?
    @Published var hasPermission: Bool = false
    @Published var recordedFileURL: URL?
    @Published var recordingState: RecordingState = .idle
    
    // MARK: - Available Microphones
    
    struct AudioDevice: Identifiable, Equatable {
        let id: AudioDeviceID
        /// The same each time that it is plugged in.
        let uid: String
        let name: String
        let isDefault: Bool
        /// The one of a MacBook with the lid closed.
        var isOff = false
        /// It is worn or plugged in. An iPhone can be in another room.
        var isAtHand = false
    }
    
    @Published private(set) var availableMicrophones: [AudioDevice] = []
    /// The one that hears: the chosen one, or the one of the system.
    @Published var selectedMicrophone: AudioDevice?
    /// Nil follows the one of the system. It is remembered.
    @Published private(set) var chosenMicrophone = UserDefaults.standard.string(forKey: "recording.microphone")
    /// Nothing at all arrives from the microphone of this recording.
    @Published private(set) var isMicrophoneSilent = false
    /// Dictation has its own microphone, and then this is false.
    var followsChosenMicrophone = true
    
    // MARK: - Recovery State
    
    /// Current recovery session ID (nil if not recording)
    private var currentSessionId: UUID?
    /// Timer for periodic recovery manifest updates
    private var recoveryHeartbeatTimer: Timer?
    /// Last duration we sent to recovery manager (avoid duplicate writes)
    private var lastRecoveryDuration: TimeInterval = 0
    /// Interval between recovery heartbeats (seconds)
    private let recoveryHeartbeatInterval: TimeInterval = 5.0
    
    // MARK: - Audio Sources
    
    enum AudioSource: String, CaseIterable, Identifiable {
        case system = "system"
        case microphone = "microphone"
        case meeting = "meeting"
        
        var id: String { rawValue }
        
        var displayName: String {
            switch self {
            case .system: return TXL.t("record.source.system", "Audio del sistema")
            case .microphone: return TXL.t("record.source.mic", "Micrófono")
            case .meeting: return TXL.t("record.source.meeting", "Reunión")
            }
        }
        
        var icon: String {
            switch self {
            case .system: return "speaker.wave.3.fill"
            case .microphone: return "mic.fill"
            case .meeting: return "person.2.wave.2.fill"
            }
        }
        
        var description: String {
            switch self {
            case .system: return TXL.t("record.source.system.desc", "Zoom, YouTube, Spotify, etc.")
            case .microphone: return TXL.t("record.source.mic.desc", "Dictado, reuniones presenciales")
            case .meeting: return TXL.t("record.source.meeting.desc", "Sistema + Micrófono")
            }
        }
    }
    
    /// Nil records the whole Mac.
    @Published var soundSource: SoundSource?

    @Published var selectedSource: AudioSource = .microphone {
        didSet { updatePermissionStatus() }
    }
    
    /// Recibe el audio capturado (hilo de audio) para el texto en vivo de Nemotron.
    /// El archivo grabado no cambia: es una copia de lectura.
    private static let levelInterval: TimeInterval = 1 / 15
    private var lastLevel: TimeInterval = 0
    private var loudest: Float = 0
    nonisolated(unsafe) var liveAudioTap: ((AVAudioPCMBuffer) -> Void)?
    /// In a meeting, the microphone without echo and the sound of the Mac, each one apart.
    nonisolated(unsafe) var liveVoicesTap: ((_ microphone: [Float], _ system: [Float]) -> Void)?

    func stopLive() { (liveAudioTap, liveVoicesTap) = (nil, nil) }

    /// Monotonic presentation time calculation for audio buffers.
    nonisolated static func presentationTime(samplesWritten: Int64, sampleRate: Double = 16000) -> CMTime {
        MeetingAudioMixer.presentationTime(samplesWritten: samplesWritten, sampleRate: sampleRate)
    }

    // MARK: - Private Properties
    
    private var stream: SCStream?
    private var streamOutput: AudioStreamOutput?
    private var writer: MeetingTracks.Writer?
    private var mixer: MeetingAudioMixer?
    private var tracksWriter: MeetingTracks.Writer?
    let microphone = MicrophoneCapture()
    /// The sound of the Mac, which arrives a little after the microphone.
    private var systemStart: Task<Void, Error>?
    private var content: (value: SCShareableContent, date: Date)?
    private var onBegin: (() -> Void)?
    /// One after another: with a concurrent queue, the pieces could change their order.
    private static let soundQueue = DispatchQueue(label: "transcriptor.system-sound", qos: .userInitiated)
    private var durationTimer: Timer?
    private var startTime: Date?
    private var askedAt = Date()

    /// Target sample rate for Whisper (16kHz is optimal)
    private let targetSampleRate: Double = 16000
    /// Target channels (mono for speech recognition)
    private let targetChannels: UInt32 = 1
    
    private var tempOutputURL: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("recording_\(UUID().uuidString).wav")
    }

    private var isSpanishUI: Bool {
        UserDefaults.standard.string(forKey: "app_ui_language") == "es"
    }

    private func localized(_ spanish: String, _ english: String) -> String {
        isSpanishUI ? spanish : english
    }
    
    // MARK: - Initialization
    
    override init() {
        super.init()
        // Passive check only: permissions are requested when the user starts recording (spec 8.5).
        refreshPermissionStatusPassively()
        refreshMicrophoneList()
        AudioDevices.watch { [weak self] in self?.refreshMicrophoneList() }
        // The lid opens or closes.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshMicrophoneList() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshPermissionStatusPassively() }
        }
    }
    
    /// Reads the current authorisation without showing any system dialog.
    ///
    /// To ask macOS takes some milliseconds, so the views read what is kept here.
    func refreshPermissionStatusPassively() {
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio), screen = CGPreflightScreenCaptureAccess()
        if microphone != microphoneAuthorization { microphoneAuthorization = microphone }
        if (microphone == .authorized) != hasMicrophonePermission { hasMicrophonePermission = microphone == .authorized }
        if screen != hasScreenCapturePermission { hasScreenCapturePermission = screen }
        updatePermissionStatus()
    }
    
    /// Microphone authorisation without prompting.
    @Published private(set) var microphoneAuthorization = AVCaptureDevice.authorizationStatus(for: .audio)
    
    // MARK: - Microphone Enumeration
    
    /// Reads the microphones again. It is also done by itself when one comes or goes.
    func refreshMicrophoneList() {
        mixer?.isInHeadphones = AudioDevices.playsInHeadphones()
        Task {
            let microphones = await AudioDevices.microphones()
            if microphones != availableMicrophones {
                availableMicrophones = microphones
                AppLogger.shared.log("Found \(microphones.count) microphones. Default: \(microphones.first(where: \.isDefault)?.name ?? "none")", category: .recording)
            }
            if followsChosenMicrophone { useChosenMicrophone() }
        }
    }

    /// - Parameter uid: nil for the one of the system
    func choose(microphone uid: String?) {
        chosenMicrophone = uid
        UserDefaults.standard.set(uid, forKey: "recording.microphone")
        useChosenMicrophone()
    }

    func useChosenMicrophone() {
        let microphone = Self.microphone(chosen: chosenMicrophone, among: availableMicrophones)
        if microphone != selectedMicrophone { selectedMicrophone = microphone }
        guard isRecording, selectedSource != .system else { return }
        Task { await self.microphone.use(microphoneToOpen) }
    }

    /// The chosen one when it is plugged in, and otherwise the one of the system. When that one is off, another at hand.
    nonisolated static func microphone(chosen: String?, among microphones: [AudioDevice]) -> AudioDevice? {
        let wanted = microphones.first { $0.uid == chosen } ?? microphones.first(where: \.isDefault) ?? microphones.first
        guard wanted?.isOff == true else { return wanted }
        return microphones.first { $0.isAtHand && !$0.isOff } ?? wanted
    }

    /// The one of the system is not named, so that a change of it is followed.
    var microphoneToOpen: AudioDeviceID? { selectedMicrophone.flatMap { $0.isDefault ? nil : $0.id } }
    
    // MARK: - Permissions
    
    @Published var hasMicrophonePermission: Bool = false
    @Published var hasScreenCapturePermission: Bool = false
    
    func checkPermission() async {
        // Only check permission for the selected source
        switch selectedSource {
        case .microphone:
            await checkMicrophonePermission()
        case .system:
            await checkScreenCapturePermission()
        case .meeting:
            await checkMicrophonePermission()
            await checkScreenCapturePermission()
        }
        
        updatePermissionStatus()
    }
    
    private func updatePermissionStatus() {
        switch selectedSource {
        case .microphone:
            hasPermission = hasMicrophonePermission
        case .system:
            hasPermission = hasScreenCapturePermission
        case .meeting:
            hasPermission = hasMicrophonePermission && hasScreenCapturePermission
        }
    }
    
    /// Check microphone permission (for microphone recording)
    private func checkMicrophonePermission() async {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            hasMicrophonePermission = true
        case .notDetermined:
            // Request permission
            hasMicrophonePermission = await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            hasMicrophonePermission = false
        @unknown default:
            hasMicrophonePermission = false
        }
        
        microphoneAuthorization = AVCaptureDevice.authorizationStatus(for: .audio)
        AppLogger.shared.log("Microphone permission: \(hasMicrophonePermission)", level: .info, category: .recording)
    }
    
    /// Check screen capture permission (for system audio)
    private func checkScreenCapturePermission() async {
        // To ask for the content of the screen takes long, and it is only needed to show the dialog.
        guard !CGPreflightScreenCaptureAccess() else { return hasScreenCapturePermission = true }
        do {
            // This will trigger the permission dialog if not granted
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            hasScreenCapturePermission = true
        } catch {
            hasScreenCapturePermission = false
            AppLogger.shared.log("ScreenCaptureKit permission check failed: \(error)", level: .warning, category: .recording)
        }
    }
    
    func requestPermission() async {
        switch selectedSource {
        case .microphone:
            await requestMicrophonePermission()
        case .system:
            await requestScreenCapturePermission()
        case .meeting:
            if !hasMicrophonePermission {
                await requestMicrophonePermission()
            }
            if !hasScreenCapturePermission {
                await requestScreenCapturePermission()
            }
            updatePermissionStatus()
        }
    }
    
    private func requestMicrophonePermission() async {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        hasMicrophonePermission = granted
        microphoneAuthorization = AVCaptureDevice.authorizationStatus(for: .audio)
        
        if !granted {
            // Open System Preferences to microphone settings
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
        }
        
        updatePermissionStatus()
    }
    
    private func requestScreenCapturePermission() async {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            hasScreenCapturePermission = true
        } catch {
            hasScreenCapturePermission = false
            // Open System Preferences to screen recording settings
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
        
        updatePermissionStatus()
    }
    
    // MARK: - Recording Control
    
    /// - Parameter onBegin: when the first source is heard. The sound of the Mac can arrive a little later.
    func startRecording(onBegin: (() -> Void)? = nil) async {
        guard !isRecording else { return }
        self.onBegin = onBegin
        defer { self.onBegin = nil }
        
        errorMessage = nil
        recordedFileURL = nil
        recordingState = .preparingAudio
        
        // Check and request permission based on source
        await checkPermission()
        
        if !hasPermission {
            // Request permission and show error
            await requestPermission()
            
            if !hasPermission {
                switch selectedSource {
                case .microphone:
                    errorMessage = TXL.t(
                        "record.permission.mic",
                        "Se requiere permiso de micrófono. Actívalo en Configuración del Sistema → Privacidad y Seguridad → Micrófono."
                    )
                case .system:
                    errorMessage = TXL.t(
                        "record.permission.screen",
                        "Se requiere permiso de Grabación de Pantalla. Actívalo en Configuración del Sistema → Privacidad y Seguridad → Grabación de Pantalla."
                    )
                case .meeting:
                    if !hasMicrophonePermission && !hasScreenCapturePermission {
                        errorMessage = TXL.t(
                            "record.permission.meeting.both",
                            "Se requieren permisos de Micrófono y Grabación de Pantalla. Actívalos en Ajustes del Sistema → Privacidad y Seguridad."
                        )
                    } else if !hasMicrophonePermission {
                        errorMessage = TXL.t(
                            "record.permission.meeting.mic",
                            "Se requiere permiso de Micrófono para el modo Reunión. Actívalo en Ajustes del Sistema → Privacidad y Seguridad → Micrófono."
                        )
                    } else {
                        errorMessage = TXL.t(
                            "record.permission.meeting.screen",
                            "Se requiere permiso de Grabación de Pantalla para el modo Reunión. Actívalo en Ajustes del Sistema → Privacidad y Seguridad → Grabación de Pantalla."
                        )
                    }
                }
                recordingState = .failed(error: .permissionDenied)
                AppLogger.shared.log("Permission denied for \(selectedSource.rawValue)", level: .warning, category: .recording)
                return
            }
        }
        
        AppLogger.shared.log("Starting recording with source: \(selectedSource.rawValue)", category: .recording)
        askedAt = Date()
        isMicrophoneSilent = false
        
        do {
            isStopping = false
            // Start recovery session first (write-ahead logging)
            recordingState = .initializingCapture
            let (sessionId, audioURL) = try await RecoveryManager.shared.beginRecordingSession(
                source: selectedSource.rawValue
            )
            currentSessionId = sessionId
            AppLogger.shared.log("Recovery session started: \(sessionId)", category: .recording)
            
            switch selectedSource {
            case .system:
                try await startSystemAudioCapture(outputURL: audioURL)
            case .microphone:
                try await startMicrophoneCapture(outputURL: audioURL)
            case .meeting:
                try await startMeetingCapture(outputURL: audioURL)
            }
            
        } catch where isStopping {
            // The user has stopped it while the sound of the Mac was opening.
            return
        } catch let error as RecordingError {
            await abandon()
            recordingState = .failed(error: error)
            errorMessage = localized(
                "Error al iniciar grabación: \(error.localizedDescription)",
                "Error starting recording: \(error.localizedDescription)"
            )
            AppLogger.shared.logError(error, context: "Recording start failed", category: .recording)
            
            // Cancel recovery session if we started one
            if let sessionId = currentSessionId {
                try? await RecoveryManager.shared.cancelRecordingSession(sessionId: sessionId)
                currentSessionId = nil
            }
        } catch {
            await abandon()
            let recordingError = RecordingError.writerError(error.localizedDescription)
            recordingState = .failed(error: recordingError)
            errorMessage = localized(
                "Error al iniciar grabación: \(error.localizedDescription)",
                "Error starting recording: \(error.localizedDescription)"
            )
            AppLogger.shared.logError(error, context: "Recording start failed", category: .recording)
            
            // Cancel recovery session if we started one
            if let sessionId = currentSessionId {
                try? await RecoveryManager.shared.cancelRecordingSession(sessionId: sessionId)
                currentSessionId = nil
            }
        }
    }
    
    private var isStopping = false

    private func begin(_ what: String) {
        isRecording = true
        isPaused = false
        recordingDuration = 0
        startTime = Date()
        recordingState = .recording(duration: 0)
        startDurationTimer()
        startRecoveryHeartbeat()
        AppLogger.shared.log("Recording started in \(Int(Date().timeIntervalSince(askedAt) * 1000)) ms (\(what))", category: .recording)
        onBegin?()
    }

    /// It had begun with the microphone, and the sound of the Mac has failed.
    private func abandon() async {
        stopDurationTimer()
        stopRecoveryHeartbeat()
        isRecording = false
        recordedFileURL = nil
        meter.level.send(0)
    }

    func stopRecording() async -> URL? {
        guard isRecording else { return nil }
        
        recordingState = .stopping
        isStopping = true
        AppLogger.shared.log("Stopping recording", category: .recording)
        
        stopDurationTimer()
        stopRecoveryHeartbeat()
        
        switch selectedSource {
        case .system:
            await stopSystemAudioCapture()
        case .microphone:
            await stopMicrophoneCapture()
        case .meeting:
            await stopMeetingCapture()
        }
        
        isRecording = false
        isPaused = false
        isMicrophoneSilent = false
        meter.level.send(0)
        
        // Complete recovery session
        if let sessionId = currentSessionId, let fileURL = recordedFileURL {
            recordingState = .saving
            let finalDuration = recordingDuration
            do {
                try await RecoveryManager.shared.completeRecordingSession(
                    sessionId: sessionId,
                    finalURL: fileURL
                )
                AppLogger.shared.log("Recording completed and recovery session closed", category: .recording)
                recordingState = .completed(url: fileURL, duration: finalDuration)
            } catch {
                AppLogger.shared.logError(error, context: "Failed to complete recovery session", category: .recording)
                // Still mark as completed since the recording file exists
                recordingState = .completed(url: fileURL, duration: finalDuration)
            }
            currentSessionId = nil
        }
        
        return recordedFileURL
    }
    
    /// Cancel an in-progress recording without saving
    func cancelRecording() async {
        guard isRecording else { return }
        
        recordingState = .stopping
        isStopping = true
        AppLogger.shared.log("Cancelling recording", category: .recording)
        
        stopDurationTimer()
        stopRecoveryHeartbeat()
        
        switch selectedSource {
        case .system:
            await stopSystemAudioCapture()
        case .microphone:
            await stopMicrophoneCapture()
        case .meeting:
            await stopMeetingCapture()
        }
        
        isRecording = false
        isPaused = false
        isMicrophoneSilent = false
        meter.level.send(0)
        recordingDuration = 0
        
        // Cancel recovery session and delete temp file
        if let sessionId = currentSessionId {
            try? await RecoveryManager.shared.cancelRecordingSession(sessionId: sessionId)
            AppLogger.shared.log("Recording cancelled and recovery session deleted", category: .recording)
            currentSessionId = nil
        }
        
        // Delete temp file if exists
        if let url = recordedFileURL {
            try? FileManager.default.removeItem(at: url)
            RecordingCompanions.remove(of: url)
        }
        recordedFileURL = nil
        recordingState = .idle
    }
    
    func pauseRecording() {
        guard isRecording, !isPaused else { return }
        isPaused = true
        stopDurationTimer()
        mixer?.discardPendingSystemAudio()
        meter.level.send(0)
    }
    
    func resumeRecording() {
        guard isRecording, isPaused else { return }
        isPaused = false
        mixer?.discardPendingSystemAudio()
        // The pause does not count.
        startTime = Date().addingTimeInterval(-recordingDuration)
        startDurationTimer()
    }
    
    // MARK: - System Audio Capture (ScreenCaptureKit)

    /// An app of the Mac, to record only its sound.
    struct SoundSource: Identifiable, Hashable {
        /// Its bundle.
        let id: String
        let name: String

        /// The one of the app, in the size of a menu.
        @MainActor var icon: NSImage? {
            let icon = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.icon?.copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            return icon
        }

        /// An app that is running, whether it has something open or not.
        struct Running {
            let source: SoundSource
            let process: pid_t
            let isHidden: Bool
        }

        /// The ones that the user has open now, without this one. The one already `chosen` stays while it runs.
        ///
        /// Each app is asked for its windows, and one that is busy takes its time: it is not done in the main thread.
        @MainActor static func open(keeping chosen: SoundSource?) async -> [SoundSource] {
            let own = Bundle.main.bundleIdentifier
            let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }.compactMap { app -> Running? in
                guard let id = app.bundleIdentifier, id != own, let name = app.localizedName else { return nil }
                return Running(source: SoundSource(id: id, name: name), process: app.processIdentifier, isHidden: app.isHidden)
            }
            return await Task.detached(priority: .userInitiated) {
                let visible = processesWithWindows()
                let away = running.map(\.process).filter { !visible.contains($0) && hasWindowsAway($0) }
                return open(among: running, withWindows: visible.union(away), withSound: CallDetector.bundlesWithSound(), keeping: chosen)
            }.value
        }

        /// macOS keeps running the apps whose windows are closed. An app is open with a window on the screen, hidden with ⌘H,
        /// or with sound: a call in another Space or in the Dock.
        static func open(among running: [Running], withWindows windows: Set<pid_t>, withSound sounding: [String], keeping chosen: SoundSource?) -> [SoundSource] {
            let open = running.filter { app in
                app.isHidden || windows.contains(app.process) || app.source == chosen
                    || sounding.contains { SystemAudioRecorder.isPart($0, of: app.source.id) }
            }
            return Set(open.map(\.source)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        /// In the Dock or in another Space. macOS only says it to the apps with the permission of Accessibility, which dictation uses.
        private static func hasWindowsAway(_ process: pid_t) -> Bool {
            guard AXIsProcessTrusted() else { return false }
            let app = AXUIElementCreateApplication(process)
            AXUIElementSetMessagingTimeout(app, 0.05)
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success else { return false }
            return !((windows as? [AXUIElement])?.isEmpty ?? true)
        }

        private static let smallestWindow: CGFloat = 100

        private static func processesWithWindows() -> Set<pid_t> {
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
            return Set(windows.compactMap { window in
                guard window[kCGWindowLayer] as? Int == 0, let process = window[kCGWindowOwnerPID] as? pid_t,
                      let bounds = window[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                      min(frame.width, frame.height) >= smallestWindow else { return nil }
                return process
            })
        }
    }

    /// The whole Mac, or only the app that the user has chosen with the processes that sound for it.
    private func contentFilter(for content: SCShareableContent, display: SCDisplay) throws -> SCContentFilter {
        guard let app = soundSource else { return SCContentFilter(display: display, excludingWindows: []) }
        let own = content.applications.filter { Self.isPart($0.bundleIdentifier, of: app.id) }
        guard !own.isEmpty else { throw RecordingError.audioEngineFailure(TXL.f("record.app.closed", "%@ no está abierta", app.name)) }
        return SCContentFilter(display: display, including: own, exceptingWindows: [])
    }

    nonisolated static func isPart(_ bundle: String, of app: String) -> Bool {
        bundle == app || bundle.hasPrefix(app + ".") || (app == "com.apple.Safari" && bundle.hasPrefix("com.apple.WebKit"))
    }
    
    private static let contentAge: TimeInterval = 10

    /// To know what can be recorded takes most of the time of the start, so the menu asks for it before.
    func prepareSystemSound() async {
        guard hasScreenCapturePermission else { return }
        _ = try? await readContent()
    }

    private func readContent() async throws -> SCShareableContent {
        let new = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        content = (new, Date())
        return new
    }

    /// The processes of an app come and go. For the whole Mac, the screen is enough.
    private func recentContent() async throws -> SCShareableContent {
        if let content, Date().timeIntervalSince(content.date) < Self.contentAge { return content.value }
        return try await readContent()
    }

    /// Gives what the Mac plays, in one channel at 16 kHz.
    private func startStream(onSound: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        let content = try await recentContent()
        guard let display = content.displays.first else { throw RecordingError.noDisplayAvailable }

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = Int(targetSampleRate)
        config.channelCount = Int(targetChannels)
        // It always has a picture, though nobody uses it.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.showsCursor = false

        let output = AudioStreamOutput { sampleBuffer in
            guard let pcm = AVAudioPCMBuffer.fromSampleBuffer(sampleBuffer), pcm.frameLength > 0 else { return }
            onSound(pcm)
        }
        let stream = SCStream(filter: try contentFilter(for: content, display: display), configuration: config, delegate: nil)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: Self.soundQueue)
        try await stream.startCapture()
        (self.stream, streamOutput) = (stream, output)
    }

    private func stopStream() async {
        do {
            try await stream?.stopCapture()
        } catch {
            AppLogger.shared.log("Error stopping stream: \(error)", level: .warning, category: .recording)
        }
        (stream, streamOutput) = (nil, nil)
    }

    /// 16-bit WAV: AAC at 16 kHz failed with «Cannot encode».
    private func openWriter(beside outputURL: URL) throws -> URL {
        let url = outputURL.deletingPathExtension().appendingPathExtension("wav")
        writer = try MeetingTracks.Writer(url: url, sampleRate: targetSampleRate, channels: 1)
        return url
    }

    private func closeWriter() {
        if let error = writer?.finish() {
            errorMessage = localized(
                "Error al guardar la grabación: \(error.localizedDescription)",
                "Error saving recording: \(error.localizedDescription)"
            )
        }
        writer = nil
    }

    private func startSystemAudioCapture(outputURL: URL) async throws {
        await microphone.stop()
        let url = try openWriter(beside: outputURL), writer = writer
        do {
            try await startStream { [weak self] pcm in
                guard let self, !self.isPaused else { return }
                writer?.append([pcm.toFloatArray()])
                self.liveAudioTap?(pcm)
                self.show(pcm)
            }
        } catch {
            closeWriter()
            throw error
        }
        recordedFileURL = url
        begin("system")
    }

    private func stopSystemAudioCapture() async {
        await stopStream()
        closeWriter()
    }

    // MARK: - Microphone

    private func startMicrophone(onSound: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        AppLogger.shared.log("Using microphone: \(selectedMicrophone?.name ?? "the one of the system")", category: .recording)
        try await microphone.start(.init(device: microphoneToOpen), onSilence: { [weak self] isSilent in
            AppLogger.shared.log("Microphone without sound: \(isSilent)", level: isSilent ? .warning : .info, category: .recording)
            Task { @MainActor in self?.isMicrophoneSilent = isSilent && self?.isRecording == true }
        }, onSound: onSound)
    }

    private func startMicrophoneCapture(outputURL: URL) async throws {
        let url = try openWriter(beside: outputURL), writer = writer
        do {
            try await startMicrophone { [weak self] sound in
                guard let self, !self.isPaused else { return }
                writer?.append([sound.toFloatArray()])
                self.liveAudioTap?(sound)
                self.show(sound)
            }
        } catch {
            closeWriter()
            throw error
        }
        recordedFileURL = url
        begin("microphone")
    }

    private func stopMicrophoneCapture() async {
        await microphone.stop()
        closeWriter()
    }

    // MARK: - Meeting (system and microphone)

    private func startMeetingCapture(outputURL: URL) async throws {
        let url = try openWriter(beside: outputURL), writer = writer

        // Each voice is also kept apart, to transcribe both when they speak at once.
        do {
            tracksWriter = try MeetingTracks.Writer(url: MeetingTracks.url(beside: url), sampleRate: targetSampleRate)
        } catch {
            AppLogger.shared.logError(error, context: "Meeting recorded without separate tracks", category: .recording)
        }

        let mixer = MeetingAudioMixer(
            sampleRate: targetSampleRate, maxSystemBacklog: 8000, echo: EchoCanceller(),
            onTracks: { [tracksWriter] in tracksWriter?.append(microphone: $0, system: $1) },
            onVoices: { [weak self] in self?.liveVoicesTap?($0, $1) }
        ) { [weak self] samples in
            writer?.append([samples])
            self?.show(samples)
        }
        mixer.isInHeadphones = AudioDevices.playsInHeadphones()
        self.mixer = mixer

        let hearSystem: (AVAudioPCMBuffer) -> Void = { [weak self] pcm in
            guard self?.isPaused == false else { return }
            mixer.appendSystem(pcm.toFloatArray())
        }
        let hearVoice: (AVAudioPCMBuffer) -> Void = { [weak self] sound in
            guard self?.isPaused == false else { return }
            mixer.appendMicrophone(sound.toFloatArray())
        }
        do {
            // Nobody waits for the sound of the Mac to begin to speak.
            let system = Task { try await startStream(onSound: hearSystem) }
            systemStart = system
            try await startMicrophone(onSound: hearVoice)
            recordedFileURL = url
            begin("microphone")
            try await system.value
            AppLogger.shared.log("Sound of the Mac in \(Int(Date().timeIntervalSince(askedAt) * 1000)) ms", category: .recording)
        } catch {
            guard !isStopping else { throw error }
            _ = await systemStart?.result
            await microphone.stop()
            await stopStream()
            closeTracks()
            closeWriter()
            throw error
        }
    }

    private func closeTracks() {
        mixer?.reset()
        mixer = nil
        tracksWriter?.finish()
        tracksWriter = nil
    }

    private func stopMeetingCapture() async {
        await microphone.stop()
        _ = await systemStart?.result
        systemStart = nil
        await stopStream()
        mixer?.finish()

        // Write energy profile before resetting mixer
        if let mixer, let url = recordedFileURL {
            let loudest = mixer.energy.reduce((mic: Float(0), system: Float(0))) { (max($0.mic, $1.mic), max($0.system, $1.system)) }
            AppLogger.shared.log("Meeting levels: microphone \(Self.decibels(loudest.mic)) dB, system \(Self.decibels(loudest.system)) dB, echo \(mixer.echoReduction.map { "\(Int($0)) dB less" } ?? "none")", category: .recording)
            do {
                try mixer.energyProfileData().write(to: RecordingCompanions.energy(of: url), options: .atomic)
            } catch {
                AppLogger.shared.log("Failed to write meeting energy profile: \(error)", level: .warning, category: .recording)
            }
        }
        closeTracks()
        closeWriter()
    }

    private static func decibels(_ rms: Float) -> Int { Int(20 * log10(max(rms, 0.000_01))) }

    // MARK: - Audio Level Visualization
    
    /// Shows its level. A meeting brings 50 buffers a second, more than the eye needs.
    func show(_ buffer: AVAudioPCMBuffer) { show(buffer.toFloatArray()) }

    private func show(_ samples: [Float]) {
        // The loudest since the last time: between two of them there can be a whole syllable.
        loudest = max(loudest, AudioLevel.value(of: samples))
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevel >= Self.levelInterval else { return }
        let level = loudest
        (lastLevel, loudest) = (now, 0)
        DispatchQueue.main.async {
            self.meter.level.send(level)
        }
    }
    
    // MARK: - Timer
    
    private func startDurationTimer() {
        let capturedStartTime = self.startTime
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, let startTime = capturedStartTime else { return }
            Task { @MainActor in
                self.recordingDuration = Date().timeIntervalSince(startTime)
            }
        }
    }
    
    private func stopDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
    }
    
    // MARK: - Recovery Heartbeat
    
    /// Start periodic updates to recovery manifest
    private func startRecoveryHeartbeat() {
        lastRecoveryDuration = 0
        recoveryHeartbeatTimer = Timer.scheduledTimer(withTimeInterval: recoveryHeartbeatInterval, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                await self.sendRecoveryHeartbeat()
            }
        }
    }
    
    /// Stop recovery heartbeat timer
    private func stopRecoveryHeartbeat() {
        recoveryHeartbeatTimer?.invalidate()
        recoveryHeartbeatTimer = nil
    }
    
    /// Send current progress to recovery manager
    private func sendRecoveryHeartbeat() async {
        guard let sessionId = currentSessionId else { return }
        
        // Only update if duration has changed meaningfully (> 1 second)
        let currentDuration = recordingDuration
        guard currentDuration - lastRecoveryDuration >= 1.0 else { return }
        
        do {
            try await RecoveryManager.shared.updateRecordingProgress(
                sessionId: sessionId,
                duration: currentDuration
            )
            lastRecoveryDuration = currentDuration
        } catch {
            AppLogger.shared.logError(error, context: "Recovery heartbeat failed", category: .recording)
        }
    }
}

// MARK: - SCStream Output Handler

private class AudioStreamOutput: NSObject, SCStreamOutput {
    let handler: (CMSampleBuffer) -> Void
    
    init(handler: @escaping (CMSampleBuffer) -> Void) {
        self.handler = handler
    }
    
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        handler(sampleBuffer)
    }
}

// MARK: - AVAudioPCMBuffer Extension

extension AVAudioPCMBuffer {
    /// One channel at 16 kHz.
    static func speech(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: MicrophoneCapture.format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { if let first = $0.baseAddress { buffer.floatChannelData![0].update(from: first, count: samples.count) } }
        return buffer
    }

    /// Copia PCM de un `CMSampleBuffer` de ScreenCaptureKit (texto en vivo).
    static func fromSampleBuffer(_ sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let desc = CMSampleBufferGetFormatDescription(sampleBuffer) else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: desc)
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }

    /// Converts PCM buffer to a mono array of Float samples (normalized -1.0 to 1.0).
    func toFloatArray() -> [Float] {
        let frameCount = Int(self.frameLength)
        guard frameCount > 0 else { return [] }
        
        if let floatData = self.floatChannelData {
            let channelCount = Int(self.format.channelCount)
            if channelCount == 1 {
                return Array(UnsafeBufferPointer(start: floatData[0], count: frameCount))
            } else {
                var mono = [Float](repeating: 0, count: frameCount)
                for ch in 0..<channelCount {
                    let ptr = floatData[ch]
                    for i in 0..<frameCount {
                        mono[i] += ptr[i]
                    }
                }
                let scale = 1.0 / Float(channelCount)
                for i in 0..<frameCount {
                    mono[i] *= scale
                }
                return mono
            }
        } else if let int16Data = self.int16ChannelData {
            let channelCount = Int(self.format.channelCount)
            if channelCount == 1 {
                let ptr = int16Data[0]
                var result = [Float](repeating: 0, count: frameCount)
                for i in 0..<frameCount {
                    result[i] = Float(ptr[i]) / 32768.0
                }
                return result
            } else {
                var mono = [Float](repeating: 0, count: frameCount)
                for ch in 0..<channelCount {
                    let ptr = int16Data[ch]
                    for i in 0..<frameCount {
                        mono[i] += Float(ptr[i]) / 32768.0
                    }
                }
                let scale = 1.0 / Float(channelCount)
                for i in 0..<frameCount {
                    mono[i] *= scale
                }
                return mono
            }
        }
        return []
    }
}
