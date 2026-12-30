import Combine
import Foundation

/// Keeps the dictation model loaded, so that the text appears when the shortcut is released.
@MainActor
final class DictationReadiness: ObservableObject {
    static let shared = DictationReadiness()
    nonisolated static let keepReadyKey = "dictation.keepReady"
    static let launchDelay: Duration = .seconds(5)

    /// Memory the app gained when it loaded the model.
    @Published private(set) var memoryMB: Double?

    private var task: Task<Void, Never>?

    private init() {
        ModelMemoryManager.shared.onOtherModelReleased = { [weak self] in self?.refresh() }
    }

    /// Applies the settings: call it at launch and when the dictation, its model or the switch change.
    func refresh(after delay: Duration = .zero) {
        task?.cancel()
        task = Task(priority: .utility) {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let manager = ModelMemoryManager.shared
            let modelId = DictationPreferences.transcriptionSettings().selectedModelId
            guard UserDefaults.standard.bool(forKey: "dictationEnabled"),
                  UserDefaults.standard.bool(forKey: Self.keepReadyKey),
                  ModelStorageService.shared.isDownloaded(modelId) else {
                manager.setPinned(nil)
                memoryMB = nil
                return
            }
            manager.setPinned(modelId)
            // The queue has priority; `onOtherModelReleased` comes back here when it ends.
            guard !manager.isAnyModelInUse else { return }
            // Beside the downloaded AI there is no room for Whisper: it comes back when the other one is freed.
            guard manager.activeModelId != QwenModel.id || ModelCatalog.descriptor(id: modelId)?.engine != .whisper else { return }
            let before = MemoryMeter.currentFootprintMB()
            if await prepare(modelId) { memoryMB = max(0, MemoryMeter.currentFootprintMB() - before) }
        }
    }

    /// Loads the model if it is not loaded. Returns whether it had to.
    @discardableResult
    func prepare(_ modelId: String) async -> Bool {
        do {
            let start = Date()
            switch ModelCatalog.descriptor(id: modelId)?.engine {
            case .cohere: try await CohereEngine.shared.prepare(modelId)
            case .parakeet: try await ParakeetEngine.shared.prepare(modelId)
            case .whisper: try await WhisperEngine.shared.prepare(modelId)
            case .omnilingual: try await OmnilingualEngine.shared.prepare()
            case .nemotron, nil: return false
            }
            _ = try await SpeechDetector.shared.speech(in: [Float](repeating: 0, count: AudioLoader.speechSampleRate))
            let seconds = Date().timeIntervalSince(start)
            ModelMemoryManager.shared.notifyModelInUse(modelId)
            guard seconds > 0.1 else { return false }
            AppLogger.shared.log("Dictation model ready in \(Int(seconds * 1000)) ms: \(modelId)", category: .model)
            return true
        } catch {
            AppLogger.shared.logError(error, context: "Dictation model warm-up", category: .model)
            return false
        }
    }
}
