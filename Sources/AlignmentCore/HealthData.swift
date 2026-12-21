import Foundation

public struct SleepSegment: Hashable, Sendable {
    public enum Stage: String, Sendable, CaseIterable {
        case awake, light, deep, rem
        /// Bed time with no stage attached — an iPhone without a watch, or a
        /// third-party app, records only this. See `SleepMath.resolve`.
        case inBed

        /// Whether these minutes count as time actually asleep.
        public var isAsleep: Bool {
            switch self {
            case .light, .deep, .rem: return true
            case .awake, .inBed: return false
            }
        }
    }

    public let start: Date
    public let end: Date
    public let stage: Stage

    public init(start: Date, end: Date, stage: Stage) {
        self.start = start
        self.end = end
        self.stage = stage
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

public struct HealthSnapshot: Hashable, Sendable {
    public let date: Date
    public let sleepHours: Double?
    public let steps: Int?
    public let activeMinutes: Int?
    public let heartRateAvg: Double?
    public let sleepSegments: [SleepSegment]?

    public init(
        date: Date,
        sleepHours: Double? = nil,
        steps: Int? = nil,
        activeMinutes: Int? = nil,
        heartRateAvg: Double? = nil,
        sleepSegments: [SleepSegment]? = nil
    ) {
        self.date = date
        self.sleepHours = sleepHours
        self.steps = steps
        self.activeMinutes = activeMinutes
        self.heartRateAvg = heartRateAvg
        self.sleepSegments = sleepSegments
    }
}

public struct AppUsageSession: Hashable, Sendable {
    public let bundleId: String
    public let start: Date
    public let end: Date

    public init(bundleId: String, start: Date, end: Date) {
        self.bundleId = bundleId
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

public struct AppUsageData: Hashable, Sendable {
    public let date: Date
    /// Display name -> minutes.
    public let appMinutes: [String: Int]
    public let totalScreenTimeMinutes: Int
    /// Nil where the platform doesn't report it (iOS).
    public let unlockCount: Int?
    public let sessions: [AppUsageSession]
    /// True when the total is a floor for a user-chosen set of apps rather
    /// than the whole phone — what iOS's Screen Time API can give us.
    public let isLowerBound: Bool

    public init(
        date: Date,
        appMinutes: [String: Int],
        totalScreenTimeMinutes: Int,
        unlockCount: Int?,
        sessions: [AppUsageSession] = [],
        isLowerBound: Bool = false
    ) {
        self.date = date
        self.appMinutes = appMinutes
        self.totalScreenTimeMinutes = totalScreenTimeMinutes
        self.unlockCount = unlockCount
        self.sessions = sessions
        self.isLowerBound = isLowerBound
    }

    public var topApps: [(name: String, minutes: Int)] {
        appMinutes
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(3)
            .map { (name: $0.key, minutes: $0.value) }
    }
}
