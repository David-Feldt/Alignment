import AlignmentKit
import Foundation

/// This Mac's calendars, which iCloud, Google and the rest keep in step with
/// the phone. Once allowed, they replace the copy the phone sends.
@MainActor
public final class MacCalendar {
    public static let daysEachWay = 90

    public let service = CalendarService()
    private let store: HubStore
    private let tagger = EventTagger(useLanguageModel: false)

    public init(store: HubStore) {
        self.store = store
        service.initialize()
        service.setDisabledCalendarIds(store.disabledCalendars)
    }

    public var canEdit: Bool { service.canReadEvents }

    public func tag(_ events: [CalendarEvent]) async -> [String: EventTag] {
        await tagger.tag(events, goals: store.goals, existing: [:], userTags: store.userTags)
    }

    /// Copies about six months of events into the store.
    public func collect(now: Date = Date()) async throws {
        guard canEdit else {
            try store.setValue(nil, for: .macCalendar)
            return
        }
        let today = Calendar.current.startOfDay(for: now)
        guard let start = Calendar.current.date(byAdding: .day, value: -Self.daysEachWay, to: today),
              let end = Calendar.current.date(byAdding: .day, value: Self.daysEachWay, to: today) else { return }
        let events = service.getEvents(from: start, to: end)
        let tags = await tag(events)
        try store.saveMacCalendar(HubCalendarWindow(start: start, end: end, events: events.map {
            HubEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.end, isAllDay: $0.effectiveAllDay, goalId: tags[$0.id]?.goalId)
        }))
    }
}
