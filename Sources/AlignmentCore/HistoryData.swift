import Foundation

/// A source that can contribute to a day of history.
public enum HistorySource: String, Codable, CaseIterable, Sendable {
    case health, calendar, screenTime
}

/// One day of rolling history. Feeds both the trends view and the `/analyze`
/// prompt (last 30 days).
public struct DailyHistoryPoint: Codable, Hashable, Identifiable, Sendable {
    public let date: Date
    public let sleepHours: Double?
    public let steps: Int?
    public let activeMinutes: Int?
    public let screenTimeMinutes: Int?
    public let unlockCount: Int?
    public let topApps: [String: Int]?
    public let calendarHours: Double?
    public let calendarEventCount: Int?

    /// Which sources were connected when this day was recorded.
    ///
    /// Absence of a value can't be read as "the source had nothing" — it might
    /// equally mean the source wasn't connected yet, or that a DEBUG build
    /// filled the day from sample data. Recording what was actually connected
    /// is what lets a later sync tell those apart. `nil` marks a point written
    /// before this was tracked.
    public let recordedSources: [String]?

    public var id: String { DateKey.string(from: date) }

    public var sources: Set<HistorySource>? {
        recordedSources.map { Set($0.compactMap(HistorySource.init(rawValue:))) }
    }

    public init(
        date: Date,
        sleepHours: Double? = nil,
        steps: Int? = nil,
        activeMinutes: Int? = nil,
        screenTimeMinutes: Int? = nil,
        unlockCount: Int? = nil,
        topApps: [String: Int]? = nil,
        calendarHours: Double? = nil,
        calendarEventCount: Int? = nil,
        recordedSources: [String]? = nil
    ) {
        self.date = date
        self.sleepHours = sleepHours
        self.steps = steps
        self.activeMinutes = activeMinutes
        self.screenTimeMinutes = screenTimeMinutes
        self.unlockCount = unlockCount
        self.topApps = topApps
        self.calendarHours = calendarHours
        self.calendarEventCount = calendarEventCount
        self.recordedSources = recordedSources
    }
}
