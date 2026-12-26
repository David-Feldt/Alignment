import Foundation

/// What the phone sends the Mac hub. The phone holds the goals; an
/// edit made on the Mac is a `HubChange` that the phone makes when it syncs.
public struct HubUpload: Codable, Sendable {
    public var goals: [Goal]
    /// No longer set: always empty. Kept so older Hubs still read the upload.
    public var focus: String
    /// Nil when the calendar can't be read, so the Mac keeps what it has
    /// instead of taking "no access" for "no events".
    public var calendar: HubCalendarWindow?
    public var health: [HubHealthDay]
    /// Proposal id → accepted.
    public var decisions: [String: Bool]
    /// Ids of the Mac's changes that `goals` and the rest now include.
    public var applied: [String]
    /// Title key → the goal picked for it by hand, nil for "not a goal".
    public var userTags: [String: String?]
    public var phone: HubPhone?
    /// Rises with every upload; see `HubSequence`. Missing from older phones.
    public var sequence: Int?

    public init(
        goals: [Goal], focus: String, calendar: HubCalendarWindow?, health: [HubHealthDay], decisions: [String: Bool],
        applied: [String] = [], userTags: [String: String?] = [:], phone: HubPhone? = nil
    ) {
        self.applied = applied
        self.userTags = userTags
        self.phone = phone
        self.goals = goals
        self.focus = focus
        self.calendar = calendar
        self.health = health
        self.decisions = decisions
    }
}

/// The phone's own settings, so the Mac can show and change them.
public struct HubPhone: Codable, Hashable, Sendable {
    public struct CalendarSetting: Codable, Hashable, Identifiable, Sendable {
        public var id: String
        public var name: String
        public var isEnabled: Bool

        public init(id: String, name: String, isEnabled: Bool) {
            self.id = id
            self.name = name
            self.isEnabled = isEnabled
        }
    }

    public var calendars: [CalendarSetting]
    public var hasCalendar: Bool
    public var hasHealth: Bool

    public init(calendars: [CalendarSetting], hasCalendar: Bool, hasHealth: Bool) {
        self.calendars = calendars
        self.hasCalendar = hasCalendar
        self.hasHealth = hasHealth
    }
}

/// An edit the user made in the Mac app. Unlike a proposal it needs no second
/// yes. Assistants can't make these.
public struct HubChange: Codable, Identifiable, Hashable, Sendable {
    public enum Action: Codable, Hashable, Sendable {
        case saveGoal(Goal)
        case deleteGoal(id: String)
        case setFocus(String)
        case tagTitle(key: String, goalId: String?)
        case setCalendar(id: String, isEnabled: Bool)

        /// A newer change to the same thing replaces one still waiting.
        public var target: String {
            switch self {
            case .saveGoal(let goal): return "goal \(goal.id)"
            case .deleteGoal(let id): return "goal \(id)"
            case .setFocus: return "focus"
            case .tagTitle(let key, _): return "tag \(key)"
            case .setCalendar(let id, _): return "calendar \(id)"
            }
        }
    }

    public var id: String
    public var action: Action

    public init(id: String = UUID().uuidString, action: Action) {
        self.id = id
        self.action = action
    }
}

/// Every event between `start` and `end`; replaces whatever the Mac had there.
public struct HubCalendarWindow: Codable, Sendable {
    public var start: Date
    public var end: Date
    public var events: [HubEvent]

    public init(start: Date, end: Date, events: [HubEvent]) {
        self.start = start
        self.end = end
        self.events = events
    }
}

/// Deliberately leaves out notes, location and attendees.
public struct HubEvent: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var goalId: String?

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, goalId: String? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.goalId = goalId
    }
}

public struct HubHealthDay: Codable, Hashable, Sendable {
    public var day: String
    public var sleepHours: Double?
    public var sleepStart: Date?
    public var sleepEnd: Date?
    public var steps: Int?
    public var activeMinutes: Int?
    public var heartRateAvg: Double?

    public init(
        day: String, sleepHours: Double? = nil, sleepStart: Date? = nil, sleepEnd: Date? = nil,
        steps: Int? = nil, activeMinutes: Int? = nil, heartRateAvg: Double? = nil
    ) {
        self.day = day
        self.sleepHours = sleepHours
        self.sleepStart = sleepStart
        self.sleepEnd = sleepEnd
        self.steps = steps
        self.activeMinutes = activeMinutes
        self.heartRateAvg = heartRateAvg
    }

    public var isEmpty: Bool {
        sleepHours == nil && steps == nil && activeMinutes == nil && heartRateAvg == nil
    }
}

public struct HubReply: Codable, Sendable {
    public var proposals: [HubProposal]
    public var changes: [HubChange]
    /// Recent days' timing as the Mac sees it. Missing from older Hubs.
    public var days: [HubDayTime]?
    /// Rises with every reply; see `HubSequence`.
    public var sequence: Int?
    /// The `sequence` of the newest upload this takes in.
    public var acknowledged: Int?
    public var sentAt: Date?
    /// Where to leave messages when the Mac can't be reached, if it uses one.
    public var mailbox: String?

    public init(proposals: [HubProposal], changes: [HubChange] = [], days: [HubDayTime]? = nil) {
        self.proposals = proposals
        self.changes = changes
        self.days = days
    }
}

/// One day's timing from the Mac: its sleep, which may come from Fitbit, and
/// both devices' app use, so the phone draws the day the way the Mac does.
public struct HubDayTime: Codable, Hashable, Sendable {
    public struct Session: Codable, Hashable, Sendable {
        public var onMac: Bool
        /// A readable name, not the bundle id.
        public var app: String
        public var purpose: ActivityPurpose
        public var start: Date
        public var end: Date

        public init(onMac: Bool, app: String, purpose: ActivityPurpose, start: Date, end: Date) {
            self.onMac = onMac
            self.app = app
            self.purpose = purpose
            self.start = start
            self.end = end
        }

        public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
    }

    public var day: String
    public var sleep: [DateInterval]
    public var sessions: [Session]

    public init(day: String, sleep: [DateInterval], sessions: [Session]) {
        self.day = day
        self.sleep = sleep
        self.sessions = sessions
    }

    /// Time the Mac was in use that day, overlapping sessions counted once.
    public var macHours: Double {
        guard let date = DateKey.date(from: day) else { return 0 }
        let bounds = DateKey.dayInterval(for: date)
        var total: TimeInterval = 0, reach = bounds.start
        for session in sessions.filter(\.onMac).map(\.interval).sorted(by: { $0.start < $1.start }) {
            let start = max(session.start, reach), end = min(session.end, bounds.end)
            if end > start { total += end.timeIntervalSince(start) }
            reach = max(reach, end)
        }
        return total / 3600
    }
}

/// Something an assistant suggested over MCP. Nothing happens until it's
/// accepted on the phone or in the Mac app.
public struct HubProposal: Codable, Identifiable, Hashable, Sendable {
    public struct Block: Codable, Hashable, Sendable {
        public var title: String
        public var start: Date
        public var end: Date
        public var goalId: String?

        public init(title: String, start: Date, end: Date, goalId: String? = nil) {
            self.title = title
            self.start = start
            self.end = end
            self.goalId = goalId
        }
    }

    /// Only the fields that are set change.
    public struct GoalChange: Codable, Hashable, Sendable {
        /// Nil creates a new goal.
        public var goalId: String?
        public var title: String?
        public var description: String?
        public var timesPerPeriod: Int?
        public var period: GoalPeriod?
        public var minutes: Int?
        public var days: GoalDays?
        public var preferredTimes: [GoalTimeOfDay]?
        public var category: String?

        public init(
            goalId: String? = nil, title: String? = nil, description: String? = nil,
            timesPerPeriod: Int? = nil, period: GoalPeriod? = nil, minutes: Int? = nil,
            days: GoalDays? = nil, preferredTimes: [GoalTimeOfDay]? = nil, category: String? = nil
        ) {
            self.goalId = goalId
            self.title = title
            self.description = description
            self.timesPerPeriod = timesPerPeriod
            self.period = period
            self.minutes = minutes
            self.days = days
            self.preferredTimes = preferredTimes
            self.category = category
        }

        public func applied(to goal: Goal) -> Goal {
            var goal = goal
            if let title { goal.title = title }
            if let description { goal.description = description }
            if let timesPerPeriod { goal.timesPerPeriod = max(1, timesPerPeriod) }
            if let period { goal.period = period }
            if let minutes { goal.timeCommitmentMinutes = minutes }
            if let days { goal.days = days }
            if let preferredTimes { goal.preferredTimes = preferredTimes }
            if let category { goal.category = category }
            return goal
        }
    }

    /// Shares the proposal's id, so accepting on both devices makes one goal.
    public func newGoal(_ change: GoalChange) -> Goal {
        change.applied(to: Goal(id: id, title: change.title ?? "New goal", goalType: .habit))
    }

    public var id: String
    public var createdAt: Date
    public var reason: String?
    public var block: Block?
    public var goal: GoalChange?

    public init(id: String = UUID().uuidString, createdAt: Date = Date(), reason: String? = nil, block: Block? = nil, goal: GoalChange? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.reason = reason
        self.block = block
        self.goal = goal
    }
}

/// Orders one side's messages, which can arrive late by way of the mailbox.
/// Counted in milliseconds so it keeps rising after a reinstall, and never
/// goes back even if the clock does.
public enum HubSequence {
    public static func next(after last: Int, now: Date = Date()) -> Int {
        max(last + 1, Int(now.timeIntervalSince1970 * 1000))
    }
}

public enum HubCoding {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        // Dates as plain numbers: ISO 8601 would drop fractions of a second,
        // and events are keyed on their start.
        try JSONEncoder().encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}
