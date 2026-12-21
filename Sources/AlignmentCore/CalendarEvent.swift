import Foundation

public struct CalendarEvent: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let start: Date
    public let end: Date
    public let location: String?
    public let notes: String?
    public let calendarId: String?
    public let isAllDay: Bool
    public let isRecurring: Bool

    public init(
        id: String,
        title: String,
        start: Date,
        end: Date,
        location: String? = nil,
        notes: String? = nil,
        calendarId: String? = nil,
        isAllDay: Bool = false,
        isRecurring: Bool = false
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.location = location
        self.notes = notes
        self.calendarId = calendarId
        self.isAllDay = isAllDay
        self.isRecurring = isRecurring
    }

    /// Treat as all-day if the flag is set OR the event spans 24+ hours — some
    /// providers don't set the flag.
    public var effectiveAllDay: Bool {
        isAllDay || end.timeIntervalSince(start) >= 24 * 3600
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// True for blocks this app wrote back to the calendar.
    public var isGeneratedBlock: Bool { title.hasPrefix("[>] ") }
}

public struct DeviceCalendarInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public var isEnabled: Bool

    public init(id: String, name: String, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
    }
}
