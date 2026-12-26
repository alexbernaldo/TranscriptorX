import Foundation

/// Adds up the time spent in each job phase. Phases arrive from any thread.
final class PhaseClock: @unchecked Sendable {
    private let now: () -> TimeInterval
    private let lock = NSLock()
    private var current: (name: String, since: TimeInterval)?
    private var totals: [String: TimeInterval] = [:]

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    func enter(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        guard current?.name != name else { return }
        closeCurrent()
        current = (name, now())
    }

    /// Closes the open phase and returns the seconds of each one.
    func finish() -> [String: TimeInterval] {
        lock.lock(); defer { lock.unlock() }
        closeCurrent()
        current = nil
        return totals
    }

    private func closeCurrent() {
        guard let current else { return }
        totals[current.name, default: 0] += now() - current.since
    }
}

extension JobPhase {
    /// Stable name for measurements, without associated values.
    var measurementName: String {
        switch self {
        case .queued: return "queued"
        case .waitingModel: return "waitingModel"
        case .downloading, .fetchingSubtitles: return "downloading"
        case .downloadingLanguageModel: return "downloadingLanguageModel"
        case .loadingModel: return "loadingModel"
        case .preprocessing: return "preprocessing"
        case .downloadingVoiceModel: return "downloadingVoiceModel"
        case .transcribing: return "transcribing"
        case .downloadingSpeakerModels: return "downloadingSpeakerModels"
        case .detectingSpeakers: return "detectingSpeakers"
        case .finishing: return "finishing"
        }
    }
}
