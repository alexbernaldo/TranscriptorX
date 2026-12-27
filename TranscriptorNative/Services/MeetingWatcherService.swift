import AppKit

enum MeetingState {
    case none
    case detected(app: String, suggestedTitle: String?)

    var currentSuggestedTitle: String? {
        if case .detected(_, let title) = self { return title }
        return nil
    }
}

/// Notices when a call starts and proposes to record it. It never records by itself.
@MainActor
final class MeetingWatcherService: ObservableObject {
    static let shared = MeetingWatcherService()

    @Published private(set) var meetingState: MeetingState = .none

    private static let interval: TimeInterval = 3
    /// Some apps open the microphone for a moment to check it, and leave it for a moment when they change of device.
    private static let looksToBelieve = 2

    private var timer: Timer?
    private var app: String?
    private var looks = 0

    private init() {}

    func start(enabled: Bool) {
        guard enabled else { return stop() }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        AppLogger.shared.log("MeetingWatcher started", category: .app)
    }

    func stop() {
        guard timer != nil else { return }
        timer?.invalidate()
        (timer, app, looks) = (nil, nil, 0)
        meetingState = .none
        AppLogger.shared.log("MeetingWatcher stopped", category: .app)
    }

    private func look() {
        let hearing = CallDetector.bundlesHearing() ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map { [$0] } ?? []
        see(CallDetector.app(hearing: hearing))
    }

    /// What there is now. A call starts or ends when it is seen twice.
    func see(_ found: String?) {
        guard found != app else { return looks = 0 }
        looks += 1
        guard looks >= Self.looksToBelieve else { return }
        (app, looks) = (found, 0)
        guard let found else { return meetingState = .none }
        Task {
            let event = await MeetingCalendar.current()
            guard app == found else { return }
            let title = event?.title ?? TXL.f("meeting.title", "Reunión en %@", found)
            meetingState = .detected(app: found, suggestedTitle: title)
            NotificationCenter.default.post(name: .meetingDetected, object: nil, userInfo: ["app": found, "suggestedTitle": event?.title as Any])
        }
    }
}
