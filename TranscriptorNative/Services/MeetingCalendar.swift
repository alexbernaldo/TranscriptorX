import EventKit

/// The meeting that the calendar has now. It is only read, and only when the user has already allowed it.
enum MeetingCalendar {
    struct Event: Equatable {
        let title: String?
        let guests: [String]
    }

    /// A meeting can start a little before or after its time.
    private static let margin: TimeInterval = 300
    /// More are an announcement, not a meeting.
    private static let maximumGuests = 30

    static var isAllowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    static func current(now: Date = Date()) async -> Event? {
        guard isAllowed else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let store = EKEventStore()
            let events = store.events(matching: store.predicateForEvents(
                withStart: now.addingTimeInterval(-margin), end: now.addingTimeInterval(margin), calendars: nil))
            // A whole day is a holiday or a birthday.
            let meetings = events.filter { !$0.isAllDay && $0.status != .canceled }
            let isNow = { (event: EKEvent) in event.startDate <= now && event.endDate >= now }
            guard let event = meetings.first(where: { isNow($0) && $0.hasAttendees }) ?? meetings.first(where: isNow) ?? meetings.first else { return nil }
            let people = (event.attendees ?? []).filter { !$0.isCurrentUser && $0.participantType == .person && $0.participantStatus != .declined }
            return Event(title: event.title, guests: people.count > maximumGuests ? [] : names(of: people.map(\.name)))
        }.value
    }

    /// Only names: a calendar says the address of who it does not know.
    static func names(of participants: [String?]) -> [String] {
        var seen = Set<String>()
        return participants.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }
            .filter { !$0.contains("@") && seen.insert(KnownVoices.key(of: $0)).inserted }
    }
}
