import AlignmentKit
import Foundation

/// Made-up data for trying the Hub without Full Disk Access, and for screenshots.
/// The same date always gives the same day.
public enum HubDemo {
    /// Names for the phone apps the sample uses, which this Mac can't look up.
    public static let phoneNames = [
        "com.burbn.instagram": "Instagram", "com.google.ios.youtube": "YouTube",
        "net.whatsapp.WhatsApp": "WhatsApp", "com.spotify.client": "Spotify",
    ]

    /// Fills an empty store with 30 days of app use, sleep, a calendar and goals.
    public static func seed(_ store: HubStore, now: Date = Date()) throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let goals = MockData.goals()
        let days = (0..<30).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.reversed()

        var sessions: [AppSession] = []
        var health: [HubHealthDay] = []
        for day in days {
            var rng = Random(seed: UInt64(day.timeIntervalSince1970 / 86_400))
            let isWeekend = calendar.isDateInWeekend(day)
            let end = calendar.isDate(day, inSameDayAs: now) ? now : day.addingTimeInterval(24 * 3600)
            func add(_ device: Device, _ app: String, hour: Double, minutes: Double) {
                let start = day.addingTimeInterval(hour * 3600)
                let stop = min(start.addingTimeInterval(minutes * 60), end)
                if stop > start { sessions.append(AppSession(device: device, app: app, start: start, end: stop)) }
            }

            // Mac: work in the day, a little in the evening.
            if !isWeekend {
                var hour = 9.0 + rng.double() * 0.5
                let work = [
                    ("com.apple.dt.Xcode", 70.0), ("com.apple.Safari", 25.0), ("com.apple.Terminal", 20.0),
                    ("com.apple.mail", 15.0), ("com.apple.Notes", 15.0), ("com.apple.MobileSMS", 10.0),
                ]
                while hour < 17.5 {
                    let (app, length) = work[rng.int(work.count)]
                    let minutes = length * (0.5 + rng.double())
                    add(.mac, app, hour: hour, minutes: minutes)
                    hour += (minutes + 3 + rng.double() * 10) / 60
                    if hour > 12, hour < 12.5 { hour = 13 }
                }
            }
            add(.mac, "com.apple.Music", hour: 20 + rng.double(), minutes: 20 + rng.double() * 40)
            add(.mac, "com.apple.Safari", hour: 21.5, minutes: 15 + rng.double() * 30)

            // iPhone: short checks through the day, longer at night.
            let phone = [
                "com.burbn.instagram", "com.google.ios.youtube", "com.apple.MobileSMS", "net.whatsapp.WhatsApp",
                "com.apple.mobilesafari", "com.apple.mobilemail", "com.spotify.client",
            ]
            for _ in 0..<(isWeekend ? 22 : 14) {
                add(.iphone, phone[rng.int(phone.count)], hour: 7.5 + rng.double() * 15, minutes: 2 + rng.double() * 12)
            }
            add(.iphone, "com.google.ios.youtube", hour: 22.5, minutes: 15 + rng.double() * 30)

            let sleep = (6.2 + rng.double() * 2) * 3600
            let wake = day.addingTimeInterval((6.75 + rng.double()) * 3600)
            health.append(HubHealthDay(
                day: DateKey.string(from: day), sleepHours: (sleep / 360).rounded() / 10,
                sleepStart: wake.addingTimeInterval(-sleep), sleepEnd: wake,
                steps: 4_000 + rng.int(8_000), activeMinutes: 20 + rng.int(50), heartRateAvg: 60 + rng.double() * 10
            ))
        }
        try store.save(sessions, from: "demo")

        // The calendar, with the goal blocks tagged.
        let goal = Dictionary(uniqueKeysWithValues: goals.map { ($0.category ?? "", $0.id) })
        var events: [HubEvent] = []
        for offset in -30...14 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            let isWeekend = weekday == 1 || weekday == 7
            func event(_ title: String, _ hour: Double, _ minutes: Double, _ goalId: String? = nil) {
                let start = day.addingTimeInterval(hour * 3600)
                events.append(HubEvent(
                    id: "demo-\(DateKey.string(from: day))-\(title)", title: title, start: start,
                    end: start.addingTimeInterval(minutes * 60), goalId: goalId
                ))
            }
            if isWeekend {
                event("Long run", 9, 75, goal["activity"])
                event("Brunch with Sam", 11.5, 90)
                if weekday == 7 { event("Side project", 14, 120, goal["creative"]) }
            } else {
                event("Standup", 9.5, 30)
                if weekday == 2 || weekday == 4 { event("Design review", 11, 60) }
                if weekday == 3 { event("1:1 with Alex", 11, 30) }
                if weekday != 6 { event("Deep work", 14, 120) }
                if weekday == 3 || weekday == 5 { event("Gym", 7, 60, goal["activity"]) }
                if weekday == 6 { event("Dinner with friends", 19, 120) }
            }
            event("Reading", 21.5, 30, goal["learning"])
        }

        let window = HubCalendarWindow(
            start: calendar.date(byAdding: .day, value: -30, to: today) ?? today,
            end: calendar.date(byAdding: .day, value: 15, to: today) ?? today, events: events
        )
        _ = try store.apply(HubUpload(
            goals: goals, focus: "", calendar: window, health: health, decisions: [:],
            phone: HubPhone(
                calendars: [.init(id: "personal", name: "Personal", isEnabled: true), .init(id: "work", name: "Work", isEnabled: true)],
                hasCalendar: true, hasHealth: true
            )
        ), now: now.addingTimeInterval(-4 * 60))
        try store.setValue(String(now.addingTimeInterval(-2 * 60).timeIntervalSince1970), for: .lastCollect)
    }

    /// A small fixed generator, so each day looks the same on every launch.
    struct Random {
        private var state: UInt64
        init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 16
        }
        mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
        mutating func double() -> Double { Double(next() % 10_000) / 10_000 }
    }
}
