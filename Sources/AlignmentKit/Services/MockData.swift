import Foundation

/// Deterministic mock data for the simulator / dev builds, keyed by date so the
/// same day renders the same numbers across launches while each day looks
/// distinct. Used only when a source is unavailable in a DEBUG build.
public enum MockData {
    /// A tiny LCG so the numbers are reproducible from a date seed without
    /// depending on the platform's RNG.
    struct SeededRandom {
        private var state: UInt64
        init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }

        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 16
        }

        mutating func int(_ upperBound: Int) -> Int {
            upperBound <= 0 ? 0 : Int(next() % UInt64(upperBound))
        }

        mutating func double() -> Double { Double(next() % 10_000) / 10_000 }
    }

    static func seed(for date: Date) -> UInt64 {
        UInt64(max(0, Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970) / 86_400))
    }

    public static func calendars() -> [DeviceCalendarInfo] {
        [
            DeviceCalendarInfo(id: "mock-personal", name: "Personal"),
            DeviceCalendarInfo(id: "mock-work", name: "Work"),
            DeviceCalendarInfo(id: "mock-family", name: "Family"),
        ]
    }

    private struct EventTemplate {
        let title: String
        let hour: Int
        let minute: Int
        let durationMin: Int
        let calendarId: String
    }

    public static func events(for date: Date) -> [CalendarEvent] {
        let day = Calendar.current.startOfDay(for: date)
        var rng = SeededRandom(seed: seed(for: date))
        let weekday = Calendar.current.component(.weekday, from: day) // 1=Sun..7=Sat

        let pool = [
            EventTemplate(title: "Standup", hour: 9, minute: 0, durationMin: 30, calendarId: "mock-work"),
            EventTemplate(title: "Design review", hour: 10, minute: 0, durationMin: 60, calendarId: "mock-work"),
            EventTemplate(title: "1:1 with manager", hour: 11, minute: 0, durationMin: 30, calendarId: "mock-work"),
            EventTemplate(title: "Lunch", hour: 12, minute: 30, durationMin: 45, calendarId: "mock-personal"),
            EventTemplate(title: "Deep work block", hour: 14, minute: 0, durationMin: 90, calendarId: "mock-work"),
            EventTemplate(title: "Coffee with Sam", hour: 15, minute: 30, durationMin: 45, calendarId: "mock-personal"),
            EventTemplate(title: "Gym", hour: 17, minute: 30, durationMin: 60, calendarId: "mock-personal"),
            EventTemplate(title: "Dinner", hour: 19, minute: 0, durationMin: 60, calendarId: "mock-family"),
            EventTemplate(title: "Reading", hour: 21, minute: 0, durationMin: 30, calendarId: "mock-personal"),
        ]

        let isWeekend = weekday == 1 || weekday == 7
        let count = isWeekend ? 2 + rng.int(2) : 4 + rng.int(3)

        // Shuffle with the seeded RNG, take `count`, then restore time order.
        var shuffled = pool
        for i in stride(from: shuffled.count - 1, to: 0, by: -1) {
            shuffled.swapAt(i, rng.int(i + 1))
        }

        return shuffled.prefix(count)
            .sorted { ($0.hour * 60 + $0.minute) < ($1.hour * 60 + $1.minute) }
            .map { t in
                let start = day.addingTimeInterval(TimeInterval(t.hour * 3600 + t.minute * 60))
                return CalendarEvent(
                    id: "mock-\(DateKey.string(from: day))-\(t.title)",
                    title: t.title,
                    start: start,
                    end: start.addingTimeInterval(TimeInterval(t.durationMin * 60)),
                    calendarId: t.calendarId
                )
            }
    }

    public static func health(for date: Date) -> HealthSnapshot {
        var rng = SeededRandom(seed: seed(for: date))
        let sleepHours = ((6.0 + rng.double() * 2.5) * 10).rounded() / 10 // 6.0–8.5
        let steps = 4_000 + rng.int(8_000)
        let activeMinutes = 20 + rng.int(60)
        let heartRate = ((62.0 + rng.double() * 12) * 10).rounded() / 10

        // One contiguous sleep block ending ~7:00am.
        let day = Calendar.current.startOfDay(for: date)
        let wake = day.addingTimeInterval(7 * 3600)
        let start = wake.addingTimeInterval(-sleepHours * 3600)
        func offset(_ minutes: Int) -> Date { start.addingTimeInterval(TimeInterval(minutes * 60)) }
        let segments = [
            SleepSegment(start: start, end: offset(45), stage: .light),
            SleepSegment(start: offset(45), end: offset(135), stage: .deep),
            SleepSegment(start: offset(135), end: offset(225), stage: .rem),
            SleepSegment(start: offset(225), end: wake, stage: .light),
        ]

        return HealthSnapshot(
            date: date,
            sleepHours: sleepHours,
            steps: steps,
            activeMinutes: activeMinutes,
            heartRateAvg: heartRate,
            sleepSegments: segments
        )
    }

    private struct AppTemplate {
        let bundleId: String
        let displayName: String
        let minutes: Int
    }

    public static func appUsage(for date: Date) -> AppUsageData {
        var rng = SeededRandom(seed: seed(for: date))
        let day = Calendar.current.startOfDay(for: date)

        let apps = [
            AppTemplate(bundleId: "com.burbn.instagram", displayName: "Instagram", minutes: 35 + rng.int(40)),
            AppTemplate(bundleId: "com.google.ios.youtube", displayName: "YouTube", minutes: 25 + rng.int(45)),
            AppTemplate(bundleId: "com.tinyspeck.chatlyio", displayName: "Slack", minutes: 20 + rng.int(30)),
            AppTemplate(bundleId: "com.spotify.client", displayName: "Music", minutes: 15 + rng.int(25)),
            AppTemplate(bundleId: "com.apple.mobilemail", displayName: "Mail", minutes: 10 + rng.int(20)),
            AppTemplate(bundleId: "com.apple.mobilesafari", displayName: "Safari", minutes: 15 + rng.int(30)),
            AppTemplate(bundleId: "net.whatsapp.WhatsApp", displayName: "WhatsApp", minutes: 8 + rng.int(15)),
        ]

        let appMinutes = Dictionary(uniqueKeysWithValues: apps.map { ($0.displayName, $0.minutes) })
        let total = apps.reduce(0) { $0 + $1.minutes }

        // Spread sessions roughly across waking hours (8am–11pm).
        var sessions: [AppUsageSession] = []
        var cursor = day.addingTimeInterval(8 * 3600)
        let dayEnd = day.addingTimeInterval(23 * 3600)
        for app in apps {
            var remaining = app.minutes
            while remaining > 5 && cursor < dayEnd {
                let take = min(remaining, 5 + rng.int(15))
                sessions.append(AppUsageSession(
                    bundleId: app.bundleId,
                    start: cursor,
                    end: cursor.addingTimeInterval(TimeInterval(take * 60))
                ))
                cursor = cursor.addingTimeInterval(TimeInterval((take + 10 + rng.int(40)) * 60))
                remaining -= take
            }
            cursor = day.addingTimeInterval(TimeInterval((8 + rng.int(15)) * 3600))
        }
        sessions.sort { $0.start < $1.start }

        return AppUsageData(
            date: date,
            appMinutes: appMinutes,
            totalScreenTimeMinutes: total,
            unlockCount: 40 + rng.int(60),
            sessions: sessions
        )
    }

    /// Sample goals, seeded once when the goal store is empty so they behave
    /// like real persisted goals — editable and deletable from the Goals tab.
    /// `category` must match a `GoalCategory.key`.
    public static func goals() -> [Goal] {
        let created = DateKey.date(from: "2026-01-01") ?? Date()
        return [
            Goal(
                id: "mock-goal-exercise",
                title: "Exercise 4x a week",
                description: "30 minute strength or cardio session.",
                goalType: .habit,
                timesPerPeriod: 4,
                period: .week,
                timeCommitmentMinutes: 30,
                createdAt: created,
                preferredTimes: [.morning, .evening],
                category: "activity"
            ),
            Goal(
                id: "mock-goal-reading",
                title: "Read every day",
                description: "At least 20 minutes of a book.",
                goalType: .habit,
                timeCommitmentMinutes: 20,
                createdAt: created,
                preferredTimes: [.evening],
                category: "learning"
            ),
            Goal(
                id: "mock-goal-side-project",
                title: "Ship side project v1",
                description: "Launch the MVP to a few beta users.",
                goalType: .habit,
                timesPerPeriod: 5,
                period: .week,
                days: .weekdays,
                timeCommitmentMinutes: 60,
                createdAt: created,
                preferredTimes: [.morning],
                category: "creative"
            ),
        ]
    }
}
