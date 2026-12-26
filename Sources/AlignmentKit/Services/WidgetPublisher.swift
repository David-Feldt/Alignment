import Foundation
#if os(iOS)
import WidgetKit
#endif

/// Gives the Home Screen widget its data. Works from the shared services, like
/// `HubSync`, so a background refresh can run it too.
@MainActor
enum WidgetPublisher {
    static func publish(storage: StorageService, calendar: CalendarService, health: HealthService) async {
        #if os(iOS)
        let snapshot = await make(storage: storage, calendar: calendar, health: health, previous: .load())
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func make(
        storage: StorageService, calendar: CalendarService, health: HealthService,
        previous: WidgetSnapshot? = nil, now: Date = Date()
    ) async -> WidgetSnapshot {
        let today = Calendar.current.startOfDay(for: now)
        func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today }
        let key = DateKey.string(from: today)

        // By day, as sample data only comes that way; an event over midnight
        // is in both.
        var seen: Set<String> = []
        let events = (0...1).flatMap { calendar.getEvents(for: day($0)) }.filter {
            !$0.effectiveAllDay && seen.insert("\($0.id) \($0.start.timeIntervalSince1970)").inserted
        }
        let goals = storage.getGoals()
        // Fills in whatever the app hasn't tagged yet, without saving it.
        let tags = await EventTagger(useLanguageModel: false).tag(
            events, goals: goals, existing: storage.getEventTags(), userTags: storage.getUserTags()
        )

        let categories = Dictionary(goals.map { ($0.id, $0.category) }, uniquingKeysWith: { $1 })
        var snapshot = WidgetSnapshot(
            day: key,
            sleep: await sleep(storage: storage, health: health, previous: previous, today: today),
            events: calendar.canReadEvents || !events.isEmpty
                ? events.map { event in
                    // A goal without a category is still a goal.
                    let category = tags[event.id]?.goalId.flatMap { categories[$0] }.map { $0 ?? "other" }
                    return .init(category: category, start: event.start, end: event.end)
                } : nil,
            sessions: storage.hubDays[key].map(WidgetSnapshot.sessions) ?? [],
            lastSync: storage.lastHubSync,
            goals: goals.map { .init(title: $0.title, category: $0.category, timesPerWeek: $0.timesPerWeek) }
        )
        // The widget may have heard from the Mac since the app did.
        if let previous, let newer = previous.lastSync, newer > snapshot.lastSync ?? .distantPast {
            snapshot.lastSync = newer
            if previous.day == key {
                snapshot.sessions = previous.sessions
                if !previous.sleep.isEmpty { snapshot.sleep = previous.sleep }
            }
        }
        return snapshot
    }

    /// The Mac's night when it has one, as on Review, or else Health's.
    private static func sleep(
        storage: StorageService, health: HealthService, previous: WidgetSnapshot?, today: Date
    ) async -> [DateInterval] {
        let hub = WidgetSnapshot.night(in: storage.hubDays, endingOn: today)
        if !hub.isEmpty { return hub }

        let segments = await health.snapshot(for: today)?.sleepSegments ?? []
        let night = SleepMath.merged(segments.filter { $0.stage.isAsleep })
        // Health can't be read while the phone is locked, so keep what was there.
        return night.isEmpty ? previous?.sleep(on: today) ?? [] : night
    }
}
