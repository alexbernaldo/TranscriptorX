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
        let name: String
        let isDefault: Bool
    }
    
    @Published var availableMicrophones: [AudioDevice] = []
    @Published var selectedMicrophone: AudioDevice?
    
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
    
    @Published var selectedSource: AudioSource = .microphone {
        didSet {
            // When source changes, just refresh microphone list if needed
            // Permissions are checked when user starts recording
            if selectedSource == .microphone || selectedSource == .meeting {
                refreshMicrophoneList()
            }
        }
    }
    
    /// Recibe el audio capturado (hilo de audio) para el texto en vivo de Nemotron.
    /// El archivo grabado no cambia: es una copia de lectura.
    private static let levelInterval: TimeInterval = 1 / 15
    private var lastLevel: TimeInterval = 0
    nonisolated(unsafe) var liveAudioTap: ((AVAudioPCMBuffer) -> Void)?

    /// Monotonic presentation time calculation for audio buffers.
    nonisolated static func presentationTime(samplesWritten: Int64, sampleRate: Double = 16000) -> CMTime {
        MeetingAudioMixer.presentationTime(samplesWritten: samplesWritten, sampleRate: sampleRate)
    }

    // MARK: - Private Properties
    
    private var stream: SCStream?
    private var streamOutput: AudioStreamOutput?
    private var assetWriter: AVAssetWriter?
    private var audioInput: AVAssetWriterInput?
    private var systemSamplesWritten: Int64 = 0
    private var micSamplesWritten: Int64 = 0
    private var meetingSamplesWritten: Int64 = 0
    private var mixer: MeetingAudioMixer?
    private var tracksWriter: MeetingTracks.Writer?
    private let writerLock = NSLock()
    private var audioEngine: AVAudioEngine?
    private var audioConverter: AVAudioConverter?
    private var durationTimer: Timer?
    private var flushTimer: Timer?
    private var startTime: Date?

    private func appendPCM(_ buffer: AVAudioPCMBuffer, counter: inout Int64) {
        guard buffer.frameLength > 0 else { return }
        let pts = Self.presentationTime(samplesWritten: counter, sampleRate: buffer.format.sampleRate)
        counter += Int64(buffer.frameLength)
        
        if let sampleBuffer = buffer.toCMSampleBuffer(presentationTimeStamp: pts) {
            writerLock.lock()
            if audioInput?.isReadyForMoreMediaData == true {
                audioInput?.append(sampleBuffer)
            }
            writerLock.unlock()
        }
    }
    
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
    }
    
    /// Reads the current authorisation without showing any system dialog.
    func refreshPermissionStatusPassively() {
        hasMicrophonePermission = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        hasScreenCapturePermission = CGPreflightScreenCaptureAccess()
        updatePermissionStatus()
    }
    
    /// Microphone authorisation without prompting.
    var microphoneAuthorization: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }
    
    // MARK: - Microphone Enumeration
    
    /// Refresh the list of available microphones
    func refreshMicrophoneList() {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var propertySize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &propertySize
        )
        
        guard status == noErr else {
            AppLogger.shared.log("Failed to get audio devices size: \(status)", level: .error, category: .recording)
            return
        }
        
        let deviceCount = Int(propertySize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        
        status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &propertySize,
            &deviceIDs
        )
        
        guard status == noErr else {
            AppLogger.shared.log("Failed to get audio devices: \(status)", level: .error, category: .recording)
            return
        }
        
        // Get default input device
        var defaultInputID: AudioDeviceID = 0
        var defaultPropertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var defaultSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultPropertyAddress,
            0,
            nil,
            &defaultSize,
            &defaultInputID
        )
        
        var microphones: [AudioDevice] = []
        
        for deviceID in deviceIDs {
            // Check if device has input channels
            var inputPropertyAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            
            var inputSize: UInt32 = 0
            status = AudioObjectGetPropertyDataSize(deviceID, &inputPropertyAddress, 0, nil, &inputSize)
            
            guard status == noErr, inputSize > 0 else { continue }
            
            let bufferListPointer = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: 1)
            defer { bufferListPointer.deallocate() }
            
            status = AudioObjectGetPropertyData(deviceID, &inputPropertyAddress, 0, nil, &inputSize, bufferListPointer)
            guard status == noErr else { continue }
            
            var inputChannels: UInt32 = 0
            
            // Use UnsafeMutableAudioBufferListPointer for safe iteration
            let ablPointer = UnsafeMutableAudioBufferListPointer(bufferListPointer)
            for buffer in ablPointer {
                inputChannels += buffer.mNumberChannels
            }
            
            guard inputChannels > 0 else { continue }
            
            // Get device name
            var namePropertyAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceNameCFString,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            
            var name: CFString = "" as CFString
            var nameSize = UInt32(MemoryLayout<CFString>.size)
            
            // Fix unsafe/dangling pointer warning using usage block
            status = withUnsafeMutablePointer(to: &name) { namePtr in
                AudioObjectGetPropertyData(deviceID, &namePropertyAddress, 0, nil, &nameSize, namePtr)
            }
            
            guard status == noErr else { continue }
            
            let deviceName = name as String
            let isDefault = deviceID == defaultInputID
            
            microphones.append(AudioDevice(id: deviceID, name: deviceName, isDefault: isDefault))
        }
        
        // Sort: default first, then alphabetically
        microphones.sort { 
            if $0.isDefault != $1.isDefault { return $0.isDefault }
            return $0.name < $1.name
        }
        
        availableMicrophones = microphones
        
        // Keep selectedMicrophone updated (or fall back to default if disconnected/unset)
        if let current = selectedMicrophone,
           let updated = microphones.first(where: { $0.id == current.id }) {
            selectedMicrophone = updated
        } else if let defaultMic = microphones.first(where: { $0.isDefault }) ?? microphones.first {
            selectedMicrophone = defaultMic
        } else {
            selectedMicrophone = nil
        }
        
        AppLogger.shared.log("Found \(microphones.count) microphones. Default: \(microphones.first(where: { $0.isDefault })?.name ?? "none")", level: .info, category: .recording)
    }
    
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
        
        AppLogger.shared.log("Microphone permission: \(hasMicrophonePermission)", level: .info, category: .recording)
    }
    
    /// Check screen capture permission (for system audio)
    private func checkScreenCapturePermission() async {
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
    
    func startRecording() async {
        guard !isRecording else { return }
        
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
        
        do {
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
            
            isRecording = true
            isPaused = false
            startTime = Date()
            recordingState = .recording(duration: 0)
            startDurationTimer()
            startRecoveryHeartbeat()
            
            AppLogger.shared.log("Recording started successfully", category: .recording)
            
        } catch let error as RecordingError {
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
    
    func stopRecording() async -> URL? {
        guard isRecording else { return nil }
        
        recordingState = .stopping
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
    }
    
    func resumeRecording() {
        guard isRecording, isPaused else { return }
        isPaused = false
        mixer?.discardPendingSystemAudio()
        startDurationTimer()
    }
    
    // MARK: - System Audio Capture (ScreenCaptureKit)
    
    private func startSystemAudioCapture(outputURL: URL) async throws {
        // Get available content
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        
        // Get the main display for audio capture
        guard let display = content.displays.first else {
            throw RecordingError.noDisplayAvailable
        }
        
        // Create filter - we want system audio from the whole display
        let filter = SCContentFilter(display: display, excludingWindows: [])
        
        // Configure stream for audio only
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true // Don't capture our own app's audio
        config.sampleRate = 16000 // Whisper works best with 16kHz
        config.channelCount = 1   // Mono for transcription
        
        // We still need to configure video even if we don't use it
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1) // 1 fps minimum
        config.showsCursor = false
        
        // WAV de 16 kHz mono (PCM), como el micrófono: el AAC a 16 kHz fallaba con «No se puede codificar el contenido».
        let wavURL = outputURL.deletingPathExtension().appendingPathExtension("wav")
        assetWriter = try AVAssetWriter(outputURL: wavURL, fileType: .wav)
        
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: targetChannels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        
        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput?.expectsMediaDataInRealTime = true
        
        if let audioInput = audioInput, assetWriter?.canAdd(audioInput) == true {
            assetWriter?.add(audioInput)
        }
        
        systemSamplesWritten = 0
        assetWriter?.startWriting()
        assetWriter?.startSession(atSourceTime: .zero)
        
        // Create stream output handler
        streamOutput = AudioStreamOutput { [weak self] sampleBuffer in
            self?.handleAudioSample(sampleBuffer)
        }
        
        // Create and start stream
        stream = SCStream(filter: filter, configuration: config, delegate: nil)
        
        try stream?.addStreamOutput(streamOutput!, type: .audio, sampleHandlerQueue: .global(qos: .userInitiated))
        
        try await stream?.startCapture()
        
        recordedFileURL = wavURL
        AppLogger.shared.log("System audio capture started, output: \(outputURL.path)", category: .recording)
    }
    
    private func stopSystemAudioCapture() async {
        do {
            try await stream?.stopCapture()
        } catch {
            AppLogger.shared.log("Error stopping stream: \(error)", level: .warning, category: .recording)
        }
        
        stream = nil
        streamOutput = nil
        
        // Finalize asset writer
        audioInput?.markAsFinished()
        
        if let writer = assetWriter {
            await writer.finishWriting()
            
            if writer.status == .completed {
                AppLogger.shared.log("System audio asset writer completed successfully", level: .info, category: .recording)
            } else if writer.status == .failed {
                let errorMsg = writer.error?.localizedDescription ?? localized("error desconocido", "unknown error")
                AppLogger.shared.log("System audio asset writer failed: \(errorMsg)", level: .error, category: .recording)
                errorMessage = localized(
                    "Error al guardar la grabación: \(errorMsg)",
                    "Error saving recording: \(errorMsg)"
                )
            }
        }
        
        assetWriter = nil
        audioInput = nil
        
        AppLogger.shared.log("System audio capture stopped", category: .recording)
    }
    
    private func handleAudioSample(_ sampleBuffer: CMSampleBuffer) {
        guard !isPaused else { return }
        guard let pcm = AVAudioPCMBuffer.fromSampleBuffer(sampleBuffer), pcm.frameLength > 0 else { return }
        
        appendPCM(pcm, counter: &systemSamplesWritten)
        liveAudioTap?(pcm)
        
        // Calculate audio level and waveform for visualizer
        show(pcm)
    }
    
    // MARK: - Microphone Capture (AVAudioEngine) - Optimized for Whisper
    
    private func startMicrophoneCapture(outputURL: URL) async throws {
        // Set selected microphone BEFORE creating AVAudioEngine so the engine binds
        // to the settled hardware device rather than mid-transition.
        if let selectedMic = selectedMicrophone {
            if !selectedMic.isDefault {
                try setInputDevice(deviceID: selectedMic.id)
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
            AppLogger.shared.log("Using microphone: \(selectedMic.name)", level: .info, category: .recording)
        }
        
        var engine = AVAudioEngine()
        var inputNode = engine.inputNode
        var hwFormat = inputNode.inputFormat(forBus: 0)
        var nativeFormat = inputNode.outputFormat(forBus: 0)
        
        // If CoreAudio is mid-transition (e.g. AirPods connecting/disconnecting),
        // inputFormat and outputFormat transiently disagree (e.g. 48kHz vs 44.1kHz).
        // Wait briefly and re-create the engine so installTap never raises NSException.
        if hwFormat.sampleRate != nativeFormat.sampleRate || hwFormat.sampleRate <= 0 || hwFormat.channelCount == 0 {
            try? await Task.sleep(nanoseconds: 80_000_000)
            engine = AVAudioEngine()
            inputNode = engine.inputNode
            hwFormat = inputNode.inputFormat(forBus: 0)
            nativeFormat = inputNode.outputFormat(forBus: 0)
        }
        
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
              nativeFormat.sampleRate > 0, nativeFormat.channelCount > 0 else {
            throw RecordingError.audioEngineFailure(
                localized(
                    "El micrófono seleccionado no está disponible en este momento",
                    "The selected microphone is currently unavailable"
                )
            )
        }
        
        audioEngine = engine
        micSamplesWritten = 0
        
        AppLogger.shared.log("Native mic format: \(nativeFormat.sampleRate)Hz, \(nativeFormat.channelCount) channels", level: .info, category: .recording)
        
        // Create target format for Whisper: 16kHz, Mono, Int16 (PCM)
        // Using Int16 for better compatibility with AVAssetWriter
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: targetSampleRate,
            channels: AVAudioChannelCount(targetChannels),
            interleaved: true
        ) else {
            throw RecordingError.audioEngineFailure(
                localized(
                    "No se pudo crear el formato de audio objetivo",
                    "Could not create target audio format"
                )
            )
        }
        
        // Create converter from native to target format
        guard let converter = AVAudioConverter(from: nativeFormat, to: targetFormat) else {
            // Fallback: use native format if conversion fails
            AppLogger.shared.log("Could not create converter, using native format", level: .warning, category: .recording)
            try await startMicrophoneCaptureNative(outputURL: outputURL, audioEngine: engine, inputNode: inputNode, format: nativeFormat)
            return
        }
        audioConverter = converter
        
        // Change extension to .wav for Linear PCM
        let wavURL = outputURL.deletingPathExtension().appendingPathExtension("wav")
        
        // Setup asset writer with 16kHz mono Linear PCM - optimal for Whisper
        assetWriter = try AVAssetWriter(outputURL: wavURL, fileType: .wav)
        
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: targetChannels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        
        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput?.expectsMediaDataInRealTime = true
        
        if let audioInput = audioInput, assetWriter?.canAdd(audioInput) == true {
            assetWriter?.add(audioInput)
        }
        
        assetWriter?.startWriting()
        assetWriter?.startSession(atSourceTime: .zero)
        
        // Pass format: nil so AVAudioInputNode uses its live bus format and never
        // raises an Objective-C NSInternalInconsistencyException on format mismatch.
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            self?.handleMicrophoneBufferWithConversion(buffer, targetFormat: targetFormat)
        }
        
        try engine.start()
        
        // Start flush timer for extra safety
        startFlushTimer()
        
        recordedFileURL = wavURL
        AppLogger.shared.log("Microphone capture started at \(targetSampleRate)Hz mono, output: \(wavURL.path)", level: .info, category: .recording)
    }
    
    /// Fallback: capture with native format when conversion fails
    private func startMicrophoneCaptureNative(outputURL: URL, audioEngine: AVAudioEngine, inputNode: AVAudioInputNode, format: AVAudioFormat) async throws {
        // Change extension to .wav for Linear PCM
        let wavURL = outputURL.deletingPathExtension().appendingPathExtension("wav")
        
        assetWriter = try AVAssetWriter(outputURL: wavURL, fileType: .wav)
        
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        
        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput?.expectsMediaDataInRealTime = true
        
        if let audioInput = audioInput, assetWriter?.canAdd(audioInput) == true {
            assetWriter?.add(audioInput)
        }
        
        assetWriter?.startWriting()
        assetWriter?.startSession(atSourceTime: .zero)
        
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            self?.handleMicrophoneBuffer(buffer)
        }
        
        try audioEngine.start()
        startFlushTimer()
        
        recordedFileURL = wavURL
    }
    
    /// Set the audio input device by ID
    private func setInputDevice(deviceID: AudioDeviceID) throws {
        var deviceID = deviceID
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &deviceID
        )
        
        if status != noErr {
            AppLogger.shared.log("Warning: Could not set input device (status: \(status))", level: .warning, category: .recording)
        }
    }
    
    /// Handle microphone buffer with conversion to 16kHz mono
    private func handleMicrophoneBufferWithConversion(_ buffer: AVAudioPCMBuffer, targetFormat: AVAudioFormat) {
        guard !isPaused, buffer.frameLength > 0 else { return }
        
        let converter: AVAudioConverter
        if let existing = audioConverter, existing.inputFormat == buffer.format {
            converter = existing
        } else if let created = AVAudioConverter(from: buffer.format, to: targetFormat) {
            audioConverter = created
            converter = created
        } else {
            return
        }
        
        // Calculate output frame capacity based on sample rate ratio
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outputFrameCapacity = max(1, AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)))
        
        guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrameCapacity) else {
            return
        }
        
        var error: NSError?
        var hasProvidedData = false
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if hasProvidedData {
                outStatus.pointee = .noDataNow
                return nil
            }
            hasProvidedData = true
            outStatus.pointee = .haveData
            return buffer
        }
        
        converter.convert(to: convertedBuffer, error: &error, withInputFrom: inputBlock)
        
        if let error = error {
            AppLogger.shared.log("Audio conversion error: \(error)", level: .warning, category: .recording)
            return
        }
        
        guard convertedBuffer.frameLength > 0 else { return }
        
        appendPCM(convertedBuffer, counter: &micSamplesWritten)
        liveAudioTap?(convertedBuffer)
        // Update audio level and waveform
        show(convertedBuffer)
    }
    
    private func stopMicrophoneCapture() async {
        stopFlushTimer()
        
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        audioConverter = nil
        
        audioInput?.markAsFinished()
        
        // Await async finish and verify success
        if let writer = assetWriter {
            await writer.finishWriting()
            
            if writer.status == .completed {
                AppLogger.shared.log("Asset writer completed successfully", level: .info, category: .recording)
            } else if writer.status == .failed {
                let errorMsg = writer.error?.localizedDescription ?? localized("error desconocido", "unknown error")
                AppLogger.shared.log("Asset writer failed: \(errorMsg)", level: .error, category: .recording)
                errorMessage = localized(
                    "Error al guardar la grabación: \(errorMsg)",
                    "Error saving recording: \(errorMsg)"
                )
            }
        }
        
        assetWriter = nil
        audioInput = nil
        
        AppLogger.shared.log("Microphone capture stopped", category: .recording)
    }
    
    private func handleMicrophoneBuffer(_ buffer: AVAudioPCMBuffer) {
        guard !isPaused, buffer.frameLength > 0 else { return }
        
        appendPCM(buffer, counter: &micSamplesWritten)
        liveAudioTap?(buffer)
        // Update audio level and waveform
        show(buffer)
    }
    
    // MARK: - Meeting Capture (System + Microphone Mixed)
    
    private func startMeetingCapture(outputURL: URL) async throws {
        // Set selected microphone BEFORE creating AVAudioEngine
        if let selectedMic = selectedMicrophone {
            if !selectedMic.isDefault {
                try setInputDevice(deviceID: selectedMic.id)
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
            AppLogger.shared.log("Meeting: using microphone: \(selectedMic.name)", level: .info, category: .recording)
        }
        
        var engine = AVAudioEngine()
        var inputNode = engine.inputNode
        var hwFormat = inputNode.inputFormat(forBus: 0)
        var nativeFormat = inputNode.outputFormat(forBus: 0)
        
        if hwFormat.sampleRate != nativeFormat.sampleRate || hwFormat.sampleRate <= 0 || hwFormat.channelCount == 0 {
            try? await Task.sleep(nanoseconds: 80_000_000)
            engine = AVAudioEngine()
            inputNode = engine.inputNode
            hwFormat = inputNode.inputFormat(forBus: 0)
            nativeFormat = inputNode.outputFormat(forBus: 0)
        }
        
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
              nativeFormat.sampleRate > 0, nativeFormat.channelCount > 0 else {
            throw RecordingError.audioEngineFailure(
                localized(
                    "El micrófono seleccionado no está disponible en este momento",
                    "The selected microphone is currently unavailable"
                )
            )
        }
        
        // Voice Processing (Echo Cancellation)
        do {
            try inputNode.setVoiceProcessingEnabled(true)
            if #available(macOS 14.0, *) {
                inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            }
            AppLogger.shared.log("Voice processing enabled for meeting", level: .info, category: .recording)
        } catch {
            AppLogger.shared.log("Voice processing could not be enabled: \(error)", level: .warning, category: .recording)
        }
        
        audioEngine = engine
        
        // Target format for mic conversion: 16kHz mono Float32
        guard let micTargetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw RecordingError.audioEngineFailure(
                localized("No se pudo crear el formato de audio objetivo", "Could not create target audio format")
            )
        }
        
        guard let converter = AVAudioConverter(from: nativeFormat, to: micTargetFormat) else {
            throw RecordingError.audioEngineFailure(
                localized("No se pudo crear el convertidor de audio", "Could not create audio converter")
            )
        }
        audioConverter = converter
        
        // Setup asset writer with 16kHz mono Linear PCM Int16
        let wavURL = outputURL.deletingPathExtension().appendingPathExtension("wav")
        assetWriter = try AVAssetWriter(outputURL: wavURL, fileType: .wav)
        
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: targetChannels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        
        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput?.expectsMediaDataInRealTime = true
        
        if let audioInput = audioInput, assetWriter?.canAdd(audioInput) == true {
            assetWriter?.add(audioInput)
        }
        
        meetingSamplesWritten = 0
        assetWriter?.startWriting()
        assetWriter?.startSession(atSourceTime: .zero)
        
        guard let int16Format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: targetSampleRate,
            channels: AVAudioChannelCount(targetChannels),
            interleaved: true
        ) else {
            throw RecordingError.audioEngineFailure(
                localized("No se pudo crear el formato de audio objetivo", "Could not create target audio format")
            )
        }
        
        // Each voice is also kept apart, to transcribe both when they speak at once.
        do {
            tracksWriter = try MeetingTracks.Writer(url: MeetingTracks.url(beside: wavURL), sampleRate: targetSampleRate)
        } catch {
            AppLogger.shared.logError(error, context: "Meeting recorded without separate tracks", category: .recording)
        }

        // Initialize mixer
        mixer = MeetingAudioMixer(
            sampleRate: targetSampleRate, maxSystemBacklog: 8000,
            onTracks: { [tracksWriter] in tracksWriter?.append(microphone: $0, system: $1) }
        ) { [weak self] mixedSamples in
            guard let self = self, !mixedSamples.isEmpty else { return }
            let count = mixedSamples.count
            guard let buffer = AVAudioPCMBuffer(pcmFormat: int16Format, frameCapacity: AVAudioFrameCount(count)) else { return }
            buffer.frameLength = AVAudioFrameCount(count)
            if let int16Data = buffer.int16ChannelData?[0] {
                for i in 0..<count {
                    let clamped = max(-1.0, min(1.0, mixedSamples[i]))
                    int16Data[i] = Int16(clamped * 32767.0)
                }
            }
            
            self.appendPCM(buffer, counter: &self.meetingSamplesWritten)
            self.liveAudioTap?(buffer)
            self.show(buffer)
        }
        
        // Start system audio capture (SCStream)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw RecordingError.noDisplayAvailable
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16000
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.showsCursor = false
        
        streamOutput = AudioStreamOutput { [weak self] sampleBuffer in
            self?.handleMeetingSystemSample(sampleBuffer)
        }
        
        stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream?.addStreamOutput(streamOutput!, type: .audio, sampleHandlerQueue: .global(qos: .userInitiated))
        try await stream?.startCapture()
        
        // Start microphone capture tap
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            self?.handleMeetingMicrophoneBuffer(buffer, targetFormat: micTargetFormat)
        }
        
        try engine.start()
        startFlushTimer()
        
        recordedFileURL = wavURL
        AppLogger.shared.log("Meeting capture started at \(targetSampleRate)Hz mono, output: \(wavURL.path)", level: .info, category: .recording)
    }
    
    private func handleMeetingSystemSample(_ sampleBuffer: CMSampleBuffer) {
        guard !isPaused else { return }
        guard let pcm = AVAudioPCMBuffer.fromSampleBuffer(sampleBuffer), pcm.frameLength > 0 else { return }
        let samples = pcm.toFloatArray()
        mixer?.appendSystem(samples)
    }
    
    private func handleMeetingMicrophoneBuffer(_ buffer: AVAudioPCMBuffer, targetFormat: AVAudioFormat) {
        guard !isPaused, buffer.frameLength > 0 else { return }
        
        let converter: AVAudioConverter
        if let existing = audioConverter, existing.inputFormat == buffer.format {
            converter = existing
        } else if let created = AVAudioConverter(from: buffer.format, to: targetFormat) {
            audioConverter = created
            converter = created
        } else {
            return
        }
        
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outputCapacity = max(1, AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)))
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else { return }
        
        var error: NSError?
        var hasProvidedData = false
        converter.convert(to: converted, error: &error) { _, outStatus in
            if hasProvidedData {
                outStatus.pointee = .noDataNow
                return nil
            }
            hasProvidedData = true
            outStatus.pointee = .haveData
            return buffer
        }
        
        if let error = error {
            AppLogger.shared.log("Meeting mic conversion error: \(error)", level: .warning, category: .recording)
            return
        }
        
        guard converted.frameLength > 0, let channelData = converted.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: channelData, count: Int(converted.frameLength)))
        mixer?.appendMicrophone(samples)
    }
    
    private func stopMeetingCapture() async {
        stopFlushTimer()
        
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        audioConverter = nil
        
        do {
            try await stream?.stopCapture()
        } catch {
            AppLogger.shared.log("Error stopping stream: \(error)", level: .warning, category: .recording)
        }
        stream = nil
        streamOutput = nil
        
        // Write energy profile before resetting mixer
        if let data = try? mixer?.energyProfileData(), let url = recordedFileURL {
            let energyURL = RecordingCompanions.energy(of: url)
            do {
                try data.write(to: energyURL, options: .atomic)
                AppLogger.shared.log("Meeting energy profile written: \(energyURL.path)", level: .info, category: .recording)
            } catch {
                AppLogger.shared.log("Failed to write meeting energy profile: \(error)", level: .warning, category: .recording)
            }
        }
        
        mixer?.reset()
        mixer = nil
        tracksWriter?.finish()
        tracksWriter = nil
        
        audioInput?.markAsFinished()
        
        if let writer = assetWriter {
            await writer.finishWriting()
            if writer.status == .completed {
                AppLogger.shared.log("Meeting asset writer completed successfully", level: .info, category: .recording)
            } else if writer.status == .failed {
                let errorMsg = writer.error?.localizedDescription ?? localized("error desconocido", "unknown error")
                AppLogger.shared.log("Meeting asset writer failed: \(errorMsg)", level: .error, category: .recording)
                errorMessage = localized(
                    "Error al guardar la grabación: \(errorMsg)",
                    "Error saving recording: \(errorMsg)"
                )
            }
        }
        
        assetWriter = nil
        audioInput = nil
        
        AppLogger.shared.log("Meeting capture stopped", category: .recording)
    }
    
    // MARK: - Audio Level Visualization
    
    /// Shows its level. A meeting brings 50 buffers a second, more than the eye needs.
    func show(_ buffer: AVAudioPCMBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevel >= Self.levelInterval else { return }
        lastLevel = now

        let frameLength = Int(buffer.frameLength)
        var sum: Float = 0
        
        // Handle Int16 format
        if buffer.format.commonFormat == .pcmFormatInt16, let int16Data = buffer.int16ChannelData?[0] {
            for i in 0..<frameLength {
                let sample = Float(int16Data[i]) / Float(Int16.max)
                sum += sample * sample
            }
        }
        // Handle Float32 format  
        else if let channelData = buffer.floatChannelData?[0] {
            for i in 0..<frameLength {
                let sample = channelData[i]
                sum += sample * sample
            }
        } else {
            return
        }
        
        let rms = sqrt(sum / Float(max(frameLength, 1)))
        let level = min(1.0, rms * 3)
        
        DispatchQueue.main.async {
            self.meter.level.send(level)
        }
    }
    
    // MARK: - Flush Timer (Extra Safety)
    
    /// Periodically flush audio data to disk for crash protection
    private func startFlushTimer() {
        flushTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            // The AVAssetWriter handles flushing internally
            // This timer just logs for debugging - actual flush happens automatically
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.assetWriter?.status == .writing {
                    // Writer is active and writing - data is being persisted
                    AppLogger.shared.log("Audio flush check: Writer active", level: .debug, category: .recording)
                }
            }
        }
    }
    
    private func stopFlushTimer() {
        flushTimer?.invalidate()
        flushTimer = nil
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

    func toCMSampleBuffer(presentationTimeStamp: CMTime) -> CMSampleBuffer? {
        let format = self.format
        
        var sampleBuffer: CMSampleBuffer?
        var formatDescription: CMAudioFormatDescription?
        
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: format.streamDescription,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        
        guard status == noErr, let formatDesc = formatDescription else { return nil }
        
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(format.sampleRate)),
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )
        
        guard let blockBuffer = self.toBlockBuffer() else { return nil }
        
        CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleCount: CMItemCount(self.frameLength),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        
        return sampleBuffer
    }
    
    private func toBlockBuffer() -> CMBlockBuffer? {
        // Handle Int16 format (interleaved)
        if format.commonFormat == .pcmFormatInt16, let int16Data = self.int16ChannelData {
            let dataSize = Int(self.frameLength) * MemoryLayout<Int16>.size * Int(self.format.channelCount)
            var blockBuffer: CMBlockBuffer?
            
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: dataSize,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: dataSize,
                flags: 0,
                blockBufferOut: &blockBuffer
            )
            
            guard let buffer = blockBuffer else { return nil }
            
            CMBlockBufferReplaceDataBytes(
                with: int16Data[0],
                blockBuffer: buffer,
                offsetIntoDestination: 0,
                dataLength: dataSize
            )
            
            return buffer
        }
        
        // Handle Float32 format (non-interleaved)
        guard let channelData = self.floatChannelData else { return nil }
        
        let dataSize = Int(self.frameLength) * MemoryLayout<Float>.size * Int(self.format.channelCount)
        var blockBuffer: CMBlockBuffer?
        
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: dataSize,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: dataSize,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        
        guard let buffer = blockBuffer else { return nil }
        
        CMBlockBufferReplaceDataBytes(
            with: channelData[0],
            blockBuffer: buffer,
            offsetIntoDestination: 0,
            dataLength: dataSize
        )
        
        return buffer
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
