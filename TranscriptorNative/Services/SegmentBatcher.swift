import Foundation

/// Delivers the segments in groups, so that the screen is not redrawn for each one.
final class SegmentBatcher: @unchecked Sendable {
    typealias Segment = TranscriptionService.LiveSegment

    private let interval: TimeInterval
    private let deliver: ([Segment]) -> Void
    private let lock = NSLock()
    private var waiting: [Segment] = []

    init(interval: TimeInterval = 0.4, deliver: @escaping ([Segment]) -> Void) {
        self.interval = interval
        self.deliver = deliver
    }

    func add(_ segment: Segment) {
        let isFirst = lock.withLock {
            waiting.append(segment)
            return waiting.count == 1
        }
        guard isFirst else { return }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + interval) { [self] in
            let group = drain()
            if !group.isEmpty { deliver(group) }
        }
    }

    /// The segments that were not delivered yet: call it when the work ends or fails.
    func drain() -> [Segment] {
        lock.withLock {
            defer { waiting = [] }
            return waiting
        }
    }
}
