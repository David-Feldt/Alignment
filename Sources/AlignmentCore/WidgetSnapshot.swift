import Foundation

/// What the phone app leaves in the App Group for its Home Screen widget:
/// times and goal names, but no event titles or app names. It carries
/// tomorrow's calendar too, so the widget is right after midnight.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    public struct Event: Codable, Hashable, Sendable {
        /// The category of the goal it's for, if any, which colours it.
        public var category: String?
        public var start: Date
        public var end: Date

        public init(category: String? = nil, start: Date, end: Date) {
            self.category = category
            self.start = start
            self.end = max(start, end)
        }

        public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
    }

    public struct Session: Codable, Hashable, Sendable {
        public var onMac: Bool
        public var purpose: ActivityPurpose
        public var start: Date
        public var end: Date

        public init(onMac: Bool, purpose: ActivityPurpose, start: Date, end: Date) {
            self.onMac = onMac
            self.purpose = purpose
            self.start = start
            self.end = max(start, end)
        }

        public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
    }

    public struct Goal: Codable, Hashable, Sendable {
        public var title: String
        public var category: String?
        public var timesPerWeek: Int

        public init(title: String, category: String?, timesPerWeek: Int) {
            self.title = title
            self.category = category
            self.timesPerWeek = timesPerWeek
        }
    }

    /// The day `sleep` and `sessions` belong to, as a `DateKey`.
    public var day: String
    /// The night that ended on `day`, including any of it before midnight.
    public var sleep: [DateInterval]
    /// Nil when the phone can't read the calendar.
    public var events: [Event]?
    public var sessions: [Session]
    /// When the Mac last sent app use; nil if it never has.
    public var lastSync: Date?
    /// In the user's order.
    public var goals: [Goal]

    public init(
        day: String, sleep: [DateInterval], events: [Event]?, sessions: [Session], lastSync: Date?, goals: [Goal]
    ) {
        self.day = day
        self.sleep = sleep
        self.events = events
        self.sessions = sessions
        self.lastSync = lastSync
        self.goals = goals
    }

    // MARK: - From the Mac

    /// Takes in what the Mac sent, if it's newer than what's here. Returns
    /// whether it was. Calendar and goals stay as the app left them.
    public mutating func update(with days: [HubDayTime], sentAt: Date, now: Date) -> Bool {
        guard sentAt > lastSync ?? .distantPast else { return false }
        lastSync = sentAt
        let today = DateKey.string(from: now)
        if day != today {
            day = today
            sleep = []
            sessions = []
        }
        let byDay = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { $1 })
        if let hub = byDay[today] { sessions = Self.sessions(hub) }
        let night = Self.night(in: byDay, endingOn: now)
        if !night.isEmpty { sleep = night }
        return true
    }

    public static func sessions(_ day: HubDayTime) -> [Session] {
        day.sessions.map { Session(onMac: $0.onMac, purpose: $0.purpose, start: $0.start, end: $0.end) }
    }

    /// The Mac cuts nights at midnight, so the start of one is in the day before.
    public static func night(in days: [String: HubDayTime], endingOn date: Date) -> [DateInterval] {
        let window = SleepMath.window(for: date)
        return [window.start, date]
            .flatMap { days[DateKey.string(from: $0)]?.sleep ?? [] }
            .compactMap { $0.intersection(with: window) }
            .filter { $0.duration > 0 }
    }

    // MARK: - Reading

    public func sleep(on date: Date) -> [DateInterval] { isDay(date) ? sleep : [] }

    public func sessions(onMac: Bool, on date: Date) -> [Session] {
        isDay(date) ? sessions.filter { $0.onMac == onMac } : []
    }

    /// Seconds covered by any of `intervals`, so overlaps count once.
    public static func total(_ intervals: [DateInterval], within bounds: DateInterval? = nil) -> TimeInterval {
        var total: TimeInterval = 0
        var reached = Date.distantPast
        for interval in intervals.compactMap({ bounds == nil ? $0 : $0.intersection(with: bounds!) }).sorted(by: { $0.start < $1.start }) {
            total += max(0, interval.end.timeIntervalSince(max(interval.start, reached)))
            reached = max(reached, interval.end)
        }
        return total
    }

    private func isDay(_ date: Date) -> Bool { DateKey.string(from: date) == day }

    // MARK: - Storage

    private static var file: URL? {
        #if os(iOS)
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppIdentity.appGroup)?
            .appendingPathComponent("widget.json")
        #else
        nil
        #endif
    }

    public static func load() -> WidgetSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    public func save() {
        guard let file = Self.file, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
