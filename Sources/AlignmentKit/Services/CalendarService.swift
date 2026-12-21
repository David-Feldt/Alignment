import Foundation
#if canImport(EventKit)
import EventKit
#endif
#if canImport(UIKit)
import UIKit
#endif

/// EventKit-backed calendar access. Lists calendars, reads a day, and
/// creates, updates and deletes events. Blocks the app writes back get a "[>] " prefix.
public final class CalendarService: @unchecked Sendable {
    public static let shared = CalendarService()

    #if canImport(EventKit)
    private let store = EKEventStore()
    #endif

    private(set) public var isConnected = false
    private var disabledCalendarIds: Set<String> = []

    public init() {}

    public func setDisabledCalendarIds(_ ids: [String]) {
        disabledCalendarIds = Set(ids)
    }

    /// Reflects an already-granted authorization without prompting.
    public func initialize() {
        #if canImport(EventKit)
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(iOS 17.0, macOS 14.0, *) {
            isConnected = status == .fullAccess || status == .writeOnly
        } else {
            isConnected = status == .authorized
        }
        #endif
    }

    /// `isConnected` also covers write-only access, where every day reads empty.
    package var canReadEvents: Bool {
        #if canImport(EventKit)
        return isConnected && EKEventStore.authorizationStatus(for: .event) == .fullAccess
        #else
        return false
        #endif
    }

    @discardableResult
    public func connect() async -> Bool {
        #if canImport(EventKit)
        do {
            // Full access: the app both reads the day and writes plan blocks.
            let granted = try await store.requestFullAccessToEvents()
            isConnected = granted
            return granted
        } catch {
            isConnected = false
            return false
        }
        #else
        return false
        #endif
    }

    public func getCalendars() -> [DeviceCalendarInfo] {
        #if canImport(EventKit)
        guard isConnected else {
            return debugFallback { MockData.calendars() } ?? []
        }
        return store.calendars(for: .event).map {
            DeviceCalendarInfo(
                id: $0.calendarIdentifier,
                name: $0.title,
                isEnabled: !disabledCalendarIds.contains($0.calendarIdentifier)
            )
        }
        #else
        return debugFallback { MockData.calendars() } ?? []
        #endif
    }

    public func getEvents(for date: Date) -> [CalendarEvent] {
        let day = DateKey.dayInterval(for: date)
        return getEvents(from: day.start, to: day.end)
    }

    public func getEvents(from start: Date, to end: Date) -> [CalendarEvent] {
        #if canImport(EventKit)
        guard isConnected else {
            return debugFallback { MockData.events(for: start) } ?? []
        }
        let calendars = store.calendars(for: .event)
            .filter { !disabledCalendarIds.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return [] }

        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return store.events(matching: predicate)
            .sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
            .compactMap(Self.map)
        #else
        return debugFallback { MockData.events(for: start) } ?? []
        #endif
    }

    /// Creates an event on the default calendar. Returns its identifier.
    @discardableResult
    public func createEvent(
        title: String,
        start: Date,
        end: Date,
        notes: String? = nil
    ) -> String? {
        #if canImport(EventKit)
        guard isConnected, let calendar = store.defaultCalendarForNewEvents else { return nil }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = end
        event.notes = notes
        event.calendar = calendar
        do {
            try store.save(event, span: .thisEvent, commit: true)
            return event.eventIdentifier
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }

    @discardableResult
    public func updateEvent(_ event: CalendarEvent, start: Date? = nil, end: Date? = nil) -> Bool {
        #if canImport(EventKit)
        guard isConnected, let existing = occurrence(of: event) else { return false }
        existing.startDate = start ?? event.start
        existing.endDate = end ?? event.end
        existing.title = event.title
        do {
            try store.save(existing, span: .thisEvent, commit: true)
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    @discardableResult
    public func deleteEvent(_ event: CalendarEvent) -> Bool {
        #if canImport(EventKit)
        guard isConnected, let existing = occurrence(of: event) else { return false }
        do {
            try store.remove(existing, span: .thisEvent, commit: true)
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    public func openSettings() {
        #if canImport(UIKit) && os(iOS)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        Task { @MainActor in
            UIApplication.shared.open(url)
        }
        #endif
    }

    #if canImport(EventKit)
    /// Every occurrence of a repeating event shares one id, and looking it up
    /// by id alone returns the first, so this finds the one on that day.
    private func occurrence(of event: CalendarEvent) -> EKEvent? {
        let end = max(event.end, event.start.addingTimeInterval(1))
        let predicate = store.predicateForEvents(withStart: event.start, end: end, calendars: nil)
        if let match = store.events(matching: predicate).first(where: {
            $0.eventIdentifier == event.id && $0.startDate == event.start
        }) { return match }
        // Moved since it was read: safe only if there's just one of it.
        guard let single = store.event(withIdentifier: event.id), !single.hasRecurrenceRules else { return nil }
        return single
    }

    private static func map(_ event: EKEvent) -> CalendarEvent? {
        guard let start = event.startDate, let end = event.endDate else { return nil }
        return CalendarEvent(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title ?? "(no title)",
            start: start,
            end: end,
            location: event.location,
            notes: event.notes,
            calendarId: event.calendar?.calendarIdentifier,
            isAllDay: event.isAllDay,
            isRecurring: event.hasRecurrenceRules
        )
    }
    #endif

    /// Mock data stands in only for DEBUG builds, so a release build shows "—"
    /// for a disconnected source rather than inventing numbers.
    private func debugFallback<T>(_ make: () -> T) -> T? {
        #if DEBUG && targetEnvironment(simulator)
        return make()
        #else
        return nil
        #endif
    }
}
