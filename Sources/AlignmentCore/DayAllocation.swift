import Foundation

/// How a day's 24 hours were spent, split into non-overlapping categories.
///
/// The inputs genuinely overlap — you scroll during a meeting, a nap lands
/// inside a calendar block — and a night's sleep straddles midnight, so the raw
/// totals can add up to more than a day. Rather than silently double-counting,
/// the categories are allocated against a 24-hour budget in priority order:
/// sleep first, then calendar, then phone, and whatever remains is free time.
/// Those four always sum to exactly 24. Mac time sits outside the budget.
public struct DayAllocation: Identifiable, Hashable, Sendable {
    public enum Category: String, CaseIterable, Identifiable, Sendable {
        /// What the trend draws. Free time isn't drawn: it's only a guess.
        case sleep, calendar, phone, mac

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .sleep: return "Sleep"
            case .calendar: return "Calendar"
            case .phone: return "Phone"
            case .mac: return "Mac"
            }
        }
    }

    public struct Segment: Identifiable, Hashable, Sendable {
        public let category: Category
        public let hours: Double

        public var id: String { category.rawValue }
    }

    public let date: Date
    public let sleep: Double
    public let calendar: Double
    public let phone: Double
    /// Hours on the Mac, from Alignment Hub. Outside the 24-hour budget: it's
    /// screen time, and much of it overlaps the calendar.
    public var mac: Double = 0

    public var id: String { DateKey.string(from: date) }

    public var free: Double {
        max(0, 24 - sleep - calendar - phone)
    }

    public func hours(for category: Category) -> Double {
        switch category {
        case .sleep: return sleep
        case .calendar: return calendar
        case .phone: return phone
        case .mac: return mac
        }
    }

    /// Stacked bottom-up in `Category.allCases` order.
    public var segments: [Segment] {
        Category.allCases.map { Segment(category: $0, hours: hours(for: $0)) }
    }

    /// Whether anything was actually measured — an all-free day means no data,
    /// not a day spent doing nothing, and the chart shouldn't imply otherwise.
    public var hasData: Bool {
        sleep > 0 || calendar > 0 || phone > 0 || mac > 0
    }

    /// Clamps the three measured categories into a 24-hour budget in priority
    /// order, so a day whose raw totals exceed 24 degrades predictably instead
    /// of overflowing the bar.
    public init(date: Date, sleep: Double, calendar: Double, phone: Double) {
        self.date = date
        let budgetedSleep = min(max(0, sleep), 24)
        let budgetedCalendar = min(max(0, calendar), 24 - budgetedSleep)
        let budgetedPhone = min(max(0, phone), 24 - budgetedSleep - budgetedCalendar)
        self.sleep = budgetedSleep
        self.calendar = budgetedCalendar
        self.phone = budgetedPhone
    }

    /// Builds an allocation from the day's actual intervals. Overlapping
    /// minutes are assigned once, to the highest-priority category covering
    /// them, so a phone session during a meeting counts as calendar time.
    ///
    /// `sleepHours` overrides the in-window sleep total when given: a night is
    /// attributed to the day you wake up, so the hours before midnight belong
    /// to this day even though they fall outside its clock window.
    public static func measured(
        date: Date,
        sleepSegments: [SleepSegment] = [],
        sleepHours: Double? = nil,
        events: [CalendarEvent] = [],
        sessions: [AppUsageSession] = [],
        phoneMinutes: Int? = nil
    ) -> DayAllocation {
        let dayStart = Foundation.Calendar.current.startOfDay(for: date)
        let minutesPerDay = 24 * 60
        var buckets = [Category?](repeating: nil, count: minutesPerDay)

        func fill(from start: Date, to end: Date, with category: Category) {
            let startMinute = Int((start.timeIntervalSince(dayStart) / 60).rounded(.down))
            let endMinute = Int((end.timeIntervalSince(dayStart) / 60).rounded(.up))
            let from = max(0, startMinute)
            let to = min(minutesPerDay, endMinute)
            guard from < to else { return }
            for minute in from..<to where buckets[minute] == nil {
                buckets[minute] = category
            }
        }

        // Priority order — the first category to claim a minute keeps it.
        for segment in sleepSegments where segment.stage.isAsleep {
            fill(from: segment.start, to: segment.end, with: .sleep)
        }
        for event in events where !event.effectiveAllDay {
            fill(from: event.start, to: event.end, with: .calendar)
        }
        for session in sessions {
            fill(from: session.start, to: session.end, with: .phone)
        }

        func hours(_ category: Category) -> Double {
            Double(buckets.count { $0 == category }) / 60
        }

        return DayAllocation(
            date: date,
            sleep: sleepHours ?? hours(.sleep),
            calendar: hours(.calendar),
            // Screen Time only reports a daily total, with no sessions to place.
            phone: sessions.isEmpty ? Double(phoneMinutes ?? 0) / 60 : hours(.phone)
        )
    }

    /// Builds an allocation from stored daily totals, for past days where the
    /// underlying intervals are long gone. Overlap can't be recovered from
    /// totals, so the budget clamp above is what keeps the bar honest.
    public static func fromTotals(_ point: DailyHistoryPoint) -> DayAllocation {
        DayAllocation(
            date: point.date,
            sleep: point.sleepHours ?? 0,
            calendar: point.calendarHours ?? 0,
            phone: Double(point.screenTimeMinutes ?? 0) / 60
        )
    }
}
