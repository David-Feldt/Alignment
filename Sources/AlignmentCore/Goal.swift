import Foundation

public enum GoalType: String, Codable, CaseIterable, Sendable {
    case habit, timeManagement, wellness

    public var label: String {
        switch self {
        case .habit: return "Habit"
        case .timeManagement: return "Time Management"
        case .wellness: return "Wellness"
        }
    }
}

public enum GoalPeriod: String, Codable, CaseIterable, Sendable {
    case day, week

    public var label: String { self == .day ? "a day" : "a week" }
}

/// How often a scheduled goal happens, as the editor offers it. It's a view
/// of `timesPerPeriod` and `period`, not stored on its own.
public enum GoalFrequency: String, CaseIterable, Sendable {
    case once, twice, multiple, daily

    /// The fewest and most sessions "multiple times a week" allows.
    public static let multipleRange = 3...6

    public var label: String {
        switch self {
        case .once: return "Once a week"
        case .twice: return "Twice a week"
        case .multiple: return "Multiple times a week"
        case .daily: return "Daily"
        }
    }

    public init(timesPerPeriod: Int, period: GoalPeriod) {
        switch (period, timesPerPeriod) {
        case (.day, _): self = .daily
        case (.week, ...1): self = .once
        case (.week, 2): self = .twice
        case (.week, _): self = .multiple
        }
    }

    /// The (times, period) this frequency stores as. Multiple keeps a count
    /// already in its range, so switching back to it doesn't lose the number.
    public func schedule(keeping times: Int) -> (times: Int, period: GoalPeriod) {
        switch self {
        case .once: return (1, .week)
        case .twice: return (2, .week)
        case .multiple:
            let range = Self.multipleRange
            return (min(max(times, range.lowerBound), range.upperBound), .week)
        case .daily: return (1, .day)
        }
    }
}

/// Which days a goal may fall on. Separate from how often it happens, so
/// "3 times a week, weekdays only" is sayable.
public enum GoalDays: String, Codable, CaseIterable, Sendable {
    case any, weekdays, weekends

    public var label: String {
        switch self {
        case .any: return "Any day"
        case .weekdays: return "Weekdays only"
        case .weekends: return "Weekends only"
        }
    }
}

public enum GoalTimeOfDay: String, Codable, CaseIterable, Sendable {
    case morning, afternoon, evening, night

    public var label: String {
        switch self {
        case .morning: return "Morning"
        case .afternoon: return "Afternoon"
        case .evening: return "Evening"
        case .night: return "Night"
        }
    }
}

/// How often a goal used to be described, before goals said "N times a day or
/// week". Kept only to migrate goals saved by earlier versions.
package enum LegacyGoalFrequency: String, Codable {
    case daily, weekdays, weekends, everyFewDays
}

/// A user goal, said as one sentence: *what*, *how often*, *how long*, and
/// optionally *when*.
///
///     Read, 3 times a week, 30 min each, in the evening
///
/// Every goal is something you plan: the planner books blocks for it and the
/// calendar measures it. Goals that were a tallied number ("water, 8 a day")
/// are no longer supported and fail to decode with `Goal.Retired`.
public struct Goal: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var description: String?
    public var goalType: GoalType
    /// Sessions per `period`.
    public var timesPerPeriod: Int
    public var period: GoalPeriod
    public var days: GoalDays
    /// Minutes per session; sizes the block the planner books.
    public var timeCommitmentMinutes: Int?
    public var createdAt: Date
    public var preferredTimes: [GoalTimeOfDay]
    /// Must match a `GoalCategory.key` or the goal renders under no section.
    public var category: String?

    public init(
        id: String = UUID().uuidString,
        title: String,
        description: String? = nil,
        goalType: GoalType,
        timesPerPeriod: Int = 1,
        period: GoalPeriod = .day,
        days: GoalDays = .any,
        timeCommitmentMinutes: Int? = nil,
        createdAt: Date = Date(),
        preferredTimes: [GoalTimeOfDay] = [],
        category: String? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.goalType = goalType
        self.timesPerPeriod = max(1, timesPerPeriod)
        self.period = period
        self.days = days
        self.timeCommitmentMinutes = timeCommitmentMinutes
        self.createdAt = createdAt
        self.preferredTimes = preferredTimes
        self.category = category
    }

    // MARK: - Derived

    /// Sessions expected in a week — what progress is measured against.
    public var timesPerWeek: Int {
        guard period == .day else { return timesPerPeriod }
        switch days {
        // A daily goal restricted to part of the week can't run seven times.
        case .any: return timesPerPeriod * 7
        case .weekdays: return timesPerPeriod * 5
        case .weekends: return timesPerPeriod * 2
        }
    }

    public func fallsOn(_ date: Date, calendar: Calendar = .current) -> Bool {
        let weekend = calendar.isDateInWeekend(date)
        switch days {
        case .any: return true
        case .weekdays: return !weekend
        case .weekends: return weekend
        }
    }

    /// "3 times a week · 30m each".
    public var scheduleLabel: String {
        var parts: [String] = []
        switch (period, timesPerPeriod) {
        case (.day, 1): parts.append("Daily")
        case (_, 1): parts.append("Once \(period.label)")
        case (_, 2): parts.append("Twice \(period.label)")
        default: parts.append("\(timesPerPeriod) times \(period.label)")
        }
        if let minutes = timeCommitmentMinutes, minutes > 0 {
            parts.append("\(Self.duration(minutes)) each")
        }
        if days != .any { parts.append(days.label.lowercased()) }
        return parts.joined(separator: " · ")
    }

    public var timeCommitmentLabel: String {
        timeCommitmentMinutes.map(Self.duration) ?? ""
    }

    public var preferredTimesLabel: String {
        preferredTimes.map(\.label).joined(separator: ", ")
    }

    package static func duration(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes)m" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(rest)m"
    }

    // MARK: - Migration

    /// Thrown when decoding a goal that was a tallied number rather than
    /// something planned. Storage skips these on load.
    public struct Retired: Error {}

    private enum CodingKeys: String, CodingKey {
        case id, title, description, goalType, kind, timesPerPeriod, period, days
        case timeCommitmentMinutes, targetValue, unit, createdAt
        case metricKey, preferredTimes, category, frequency, measure
    }

    /// Written by hand because `CodingKeys` carries legacy keys that no
    /// property matches; they are only ever read.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encode(goalType, forKey: .goalType)
        try container.encode(timesPerPeriod, forKey: .timesPerPeriod)
        try container.encode(period, forKey: .period)
        try container.encode(days, forKey: .days)
        try container.encodeIfPresent(timeCommitmentMinutes, forKey: .timeCommitmentMinutes)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(preferredTimes, forKey: .preferredTimes)
        try container.encodeIfPresent(category, forKey: .category)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        // Goals saved with the old "deadline" type fall back to a habit;
        // their due date and active flag are no longer read.
        goalType = (try? container.decodeIfPresent(GoalType.self, forKey: .goalType)) ?? .habit
        timeCommitmentMinutes = try container.decodeIfPresent(Int.self, forKey: .timeCommitmentMinutes)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        preferredTimes = try container.decodeIfPresent([GoalTimeOfDay].self, forKey: .preferredTimes) ?? []
        category = try container.decodeIfPresent(String.self, forKey: .category)

        // Goals saved while there were two kinds carry `kind` ("behaviour"
        // was a tallied number) or, earlier, `measure` ("amount" was the same).
        let kind = try container.decodeIfPresent(String.self, forKey: .kind)
        let legacyMeasure = try container.decodeIfPresent(String.self, forKey: .measure)
        if kind == "behaviour" || legacyMeasure == "amount" { throw Retired() }
        if let times = try container.decodeIfPresent(Int.self, forKey: .timesPerPeriod) {
            timesPerPeriod = max(1, times)
            period = try container.decodeIfPresent(GoalPeriod.self, forKey: .period) ?? .day
            days = try container.decodeIfPresent(GoalDays.self, forKey: .days) ?? .any
            return
        }

        // The oldest shape had a `frequency` and a `targetValue` that
        // sometimes meant an amount and sometimes a session length. A minutes
        // or hours target was a session length wearing the wrong hat; any
        // other target, or one Health measured, was a tally.
        let legacyFrequency = try container.decodeIfPresent(LegacyGoalFrequency.self, forKey: .frequency)
        let targetValue = try container.decodeIfPresent(Double.self, forKey: .targetValue)
        let metricKey = try container.decodeIfPresent(String.self, forKey: .metricKey)
        let unit = try container.decodeIfPresent(String.self, forKey: .unit)?.lowercased() ?? ""
        let isDuration = unit == "minutes" || unit == "hours"

        if timeCommitmentMinutes == nil, let target = targetValue {
            guard isDuration, metricKey == nil else { throw Retired() }
            timeCommitmentMinutes = Int(unit == "hours" ? target * 60 : target)
        }

        switch legacyFrequency ?? .daily {
        case .daily:
            timesPerPeriod = 1
            period = .day
            days = .any
        case .weekdays:
            timesPerPeriod = 5
            period = .week
            days = .weekdays
        case .weekends:
            timesPerPeriod = 2
            period = .week
            days = .weekends
        case .everyFewDays:
            timesPerPeriod = 3
            period = .week
            days = .any
        }
    }
}

extension String {
    /// "Once a week" reads as "once a week" mid-sentence.
    package var lowercasedFirst: String {
        isEmpty ? self : prefix(1).lowercased() + dropFirst()
    }
}

public extension Goal {
    /// Every category key, in display order. `GoalCategory` in AlignmentKit
    /// gives each its label and colour.
    package static let categories = ["life", "social", "activity", "relax", "entertainment", "creative", "learning", "productive", "other"]
}
