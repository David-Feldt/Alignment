import AlignmentCore
import Foundation

/// One day's 24 hours for the Time page.
public struct DayTime: Identifiable {
    /// In the order a minute is claimed when several apply, the way the
    /// phone's digest does it: a call during a meeting counts as calendar.
    public enum Kind: String, CaseIterable, Identifiable {
        case sleep = "Sleep", calendar = "Calendar", iphone = "iPhone", mac = "Mac", free = "Free"
        public var id: String { rawValue }
    }

    public let day: DateInterval
    public let sleep: [DateInterval]
    public let events: [HubEvent]
    public let sessions: [AppSession]
    public let health: HubHealthDay?
    /// Each minute counted once. Today stops at now; a day nothing was
    /// recorded for is empty rather than 24 free hours.
    public let hours: [Kind: Double]

    public var id: Date { day.start }
    public var screen: Report.Screen { Report.screen(sessions) }

    public var bookedHours: Double {
        Report.union(events.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
            .compactMap { $0.intersection(with: day) }.reduce(0) { $0 + $1.duration } / 3600
    }

    public func intervals(_ device: Device) -> [DateInterval] {
        Report.union(sessions.filter { $0.device == device }.map(\.interval))
    }
}

public extension Report {
    package func time(on date: Date, now: Date = Date()) throws -> DayTime {
        let day = DateKey.dayInterval(for: date)
        let health = try store.health(day: DateKey.string(from: date))
        // Tonight's sleep is filed under tomorrow, the day it ends.
        let next = try store.health(day: DateKey.string(from: day.end))
        let sleep = [health, next].compactMap { night -> DateInterval? in
            guard let start = night?.sleepStart, let end = night?.sleepEnd, end > start else { return nil }
            return DateInterval(start: start, end: end).intersection(with: day)
        }.filter { $0.duration > 0 }
        let events = try store.events(in: day).filter { !$0.isAllDay && $0.end > $0.start }
        let sessions = try store.sessions(in: day)

        let total = Int((day.duration / 60).rounded())
        let elapsed = min(total, max(0, Int(now.timeIntervalSince(day.start) / 60)))
        var minutes = [DayTime.Kind?](repeating: nil, count: elapsed)
        func fill(_ intervals: [DateInterval], _ kind: DayTime.Kind) {
            for interval in intervals {
                let from = max(0, Int((interval.start.timeIntervalSince(day.start) / 60).rounded()))
                let to = min(elapsed, Int((interval.end.timeIntervalSince(day.start) / 60).rounded()))
                for minute in from..<max(from, to) where minutes[minute] == nil { minutes[minute] = kind }
            }
        }
        func merged(_ device: Device) -> [DateInterval] { Self.union(sessions.filter { $0.device == device }.map(\.interval)) }
        fill(sleep, .sleep)
        fill(events.map { DateInterval(start: $0.start, end: $0.end) }, .calendar)
        fill(merged(.iphone), .iphone)
        fill(merged(.mac), .mac)

        var hours: [DayTime.Kind: Double] = [:]
        if minutes.contains(where: { $0 != nil }) {
            for minute in minutes { hours[minute ?? .free, default: 0] += 1.0 / 60 }
        }
        return DayTime(day: day, sleep: sleep, events: events, sessions: sessions, health: health, hours: hours)
    }
}

public extension Report {
    /// The days ending today, as the phone's Hour by hour draws them.
    package func phoneDays(
        _ count: Int = 14, now: Date = Date(), purpose: (String) -> ActivityPurpose = ActivityPurpose.suggested
    ) throws -> [HubDayTime] {
        var purposes: [String: ActivityPurpose] = [:]
        let today = Calendar.current.startOfDay(for: now)
        return try (0..<count).compactMap { offset in
            guard let date = Calendar.current.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let time = try time(on: date, now: now)
            return HubDayTime(day: DateKey.string(from: date), sleep: time.sleep, sessions: time.sessions.map { session in
                if purposes[session.app] == nil { purposes[session.app] = purpose(session.app) }
                return HubDayTime.Session(
                    onMac: session.device == .mac, app: displayName(session.app),
                    purpose: purposes[session.app] ?? .other, start: session.start, end: session.end
                )
            })
        }
    }
}
