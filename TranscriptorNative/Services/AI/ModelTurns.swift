import Foundation

/// The downloaded AI and the transcription never work at once: Whisper took almost twice the time, and both would not fit in 16 GB.
/// What comes second waits. Recording and dictating never do: the AI ends what it was answering and does not begin anything else.
@MainActor
final class ModelTurns: ObservableObject {
    static let shared = ModelTurns()

    enum Wait: Equatable { case transcription, recording, heat }

    /// What the AI is waiting for, to say it.
    @Published private(set) var waiting: Wait?
    /// Its program is opening.
    @Published var isLoading = false
    private(set) var isAIWorking = false
    private var waitingJobs = 0

    private static let pause: Duration = .milliseconds(100)
    /// A Mac that is hot rests this time at most between two answers.
    private static let longestRest: Duration = .seconds(60)

    private let speechWork: @MainActor () -> Wait?
    private let isHot: () -> Bool
    private let makeRoom: @MainActor () async -> Void
    private let releaseAI: @MainActor () async -> Void

    init(
        speechWork: @escaping @MainActor () -> Wait? = { ModelTurns.currentSpeechWork() },
        isHot: @escaping () -> Bool = { ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue },
        makeRoom: @escaping @MainActor () async -> Void = { await ModelMemoryManager.shared.makeRoom(for: QwenModel.id) },
        releaseAI: @escaping @MainActor () async -> Void = { await QwenServer.shared.stop() }
    ) {
        (self.speechWork, self.isHot, self.makeRoom, self.releaseAI) = (speechWork, isHot, makeRoom, releaseAI)
    }

    private static func currentSpeechWork() -> Wait? {
        if RecordingController.shared.isActive || DictationManager.shared.isWorking { return .recording }
        if JobManager.shared.currentJob != nil || ModelMemoryManager.shared.isAnyInUse(except: QwenModel.id) { return .transcription }
        return nil
    }

    /// Why there is no answer yet.
    var explanation: String? {
        switch waiting {
        case .transcription: return TXL.t("ai.wait.transcription", "Esperando a que termine la transcripción…")
        case .recording: return TXL.t("ai.wait.recording", "Esperando a que termines de grabar o de dictar…")
        case .heat: return TXL.t("ai.wait.heat", "El Mac está caliente. Sigue en menos de un minuto…")
        case nil: return isLoading ? TXL.f("model.status.loading", "Cargando %@…", QwenModel.name) : nil
        }
    }

    // MARK: - The AI

    func whileItIsTheTurnOfTheAI<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        try await takeTurn()
        ModelMemoryManager.shared.beginUse(QwenModel.id)
        let result: Result<T, Error>
        do { result = .success(try await work()) } catch { result = .failure(error) }
        isAIWorking = false
        await ModelMemoryManager.shared.endUse(QwenModel.id)
        return try result.get()
    }

    private func takeTurn() async throws {
        defer { waiting = nil }
        let limit = ContinuousClock.now + Self.longestRest
        while true {
            if waitingJobs > 0 {
                waiting = .transcription
            } else if let work = speechWork() {
                waiting = work
            } else if !isAIWorking {
                guard isHot(), ContinuousClock.now < limit else { break }
                waiting = .heat
            }
            try await Task.sleep(for: Self.pause)
        }
        isAIWorking = true
        await makeRoom()
    }

    // MARK: - The transcription

    /// Before a job of the queue: waits for the answer in progress and frees the memory of the AI.
    func beforeTranscribing() async {
        waitingJobs += 1
        defer { waitingJobs -= 1 }
        while isAIWorking {
            guard (try? await Task.sleep(for: Self.pause)) != nil else { return }
        }
        await releaseAI()
    }

    /// The Mac has little memory left.
    func releaseMemory() async {
        guard !isAIWorking else { return }
        await releaseAI()
    }
}
