import Foundation

private var isSpanishUI: Bool {
    UserDefaults.standard.string(forKey: "app_ui_language") == "es"
}

private func localizedState(_ spanish: String, _ english: String) -> String {
    isSpanishUI ? spanish : english
}

/// Explicit state machine for recording operations
/// Provides granular states for immediate UI feedback
enum RecordingState: Equatable {
    // Idle states
    case idle
    case requestingPermission
    
    // Initialization states (these justify "wait" to user)
    case preparingAudio          // "Preparando micrófono..."
    case initializingCapture     // "Iniciando captura..."
    
    // Active recording states
    case recording(duration: TimeInterval)
    case paused(duration: TimeInterval)
    
    // Finalization states
    case stopping                // "Finalizando grabación..."
    case saving                  // "Guardando archivo..."
    
    // Terminal states
    case completed(url: URL, duration: TimeInterval)
    case failed(error: RecordingError)
    case cancelled
    
    // MARK: - State Properties
    
    var isIdle: Bool {
        switch self {
        case .idle, .cancelled: return true
        default: return false
        }
    }
    
    var isActive: Bool {
        switch self {
        case .recording, .paused: return true
        default: return false
        }
    }
    
    var isTransitioning: Bool {
        switch self {
        case .requestingPermission, .preparingAudio, .initializingCapture, .stopping, .saving:
            return true
        default:
            return false
        }
    }
    
    var canStart: Bool {
        switch self {
        case .idle, .cancelled, .completed, .failed: return true
        default: return false
        }
    }
    
    var canStop: Bool {
        switch self {
        case .recording, .paused: return true
        default: return false
        }
    }
    
    var canPause: Bool {
        if case .recording = self { return true }
        return false
    }
    
    var canResume: Bool {
        if case .paused = self { return true }
        return false
    }
    
}

// MARK: - Recording Error

enum RecordingError: LocalizedError, Equatable {
    case permissionDenied
    case noMicrophoneAvailable
    case noDisplayAvailable
    case audioEngineFailure(String)
    case fileCreationFailed
    case encodingFailed
    case writerError(String)
    case unknown(String)
    
    var errorDescription: String? {
        userMessage
    }
    
    var userMessage: String {
        switch self {
        case .permissionDenied:
            return localizedState(
                "Permiso denegado. Actívalo en Ajustes del Sistema.",
                "Permission denied. Enable it in System Settings."
            )
        case .noMicrophoneAvailable:
            return localizedState("No se detectó ningún micrófono.", "No microphone was detected.")
        case .noDisplayAvailable:
            return localizedState("No se pudo acceder a la pantalla.", "Could not access the display.")
        case .audioEngineFailure(let detail):
            return localizedState("Error de audio: \(detail)", "Audio error: \(detail)")
        case .fileCreationFailed:
            return localizedState("No se pudo crear el archivo de audio.", "Could not create the audio file.")
        case .encodingFailed:
            return localizedState("Error al codificar el audio.", "Audio encoding failed.")
        case .writerError(let detail):
            return localizedState("Error de escritura: \(detail)", "Writer error: \(detail)")
        case .unknown(let detail):
            return localizedState("Error desconocido: \(detail)", "Unknown error: \(detail)")
        }
    }
    
    static func == (lhs: RecordingError, rhs: RecordingError) -> Bool {
        lhs.userMessage == rhs.userMessage
    }
}

