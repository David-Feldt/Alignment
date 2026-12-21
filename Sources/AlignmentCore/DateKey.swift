import Foundation

/// "yyyy-MM-dd" keys, used for storage keys.
/// Deliberately calendar-local (not UTC) so a day boundary means the user's day.
public enum DateKey {
    public static func string(from date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(from key: String, calendar: Calendar = .current) -> Date? {
        guard let parts = components(key, separator: "-", widths: [4, 2, 2]),
              parts[0] > 0, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]
        guard let date = calendar.date(from: c) else { return nil }
        let actual = calendar.dateComponents([.year, .month, .day], from: date)
        guard actual.year == c.year, actual.month == c.month, actual.day == c.day else { return nil }
        return date
    }

    /// Combines a date with an "HH:mm" clock string.
    public static func dateTime(on date: Date, clock: String, calendar: Calendar = .current) -> Date? {
        guard let parts = components(clock, separator: ":", widths: [2, 2]),
              (0...23).contains(parts[0]), (0...59).contains(parts[1]),
              let result = calendar.date(
                bySettingHour: parts[0], minute: parts[1], second: 0,
                of: calendar.startOfDay(for: date), matchingPolicy: .strict,
                repeatedTimePolicy: .first
              ), calendar.isDate(result, inSameDayAs: date) else { return nil }
        return result
    }

    /// Snaps to the nearest multiple of `minutes`, seconds dropped. Ties round
    /// up, so 10:07:30 with a 15-minute step gives 10:15.
    public static func rounded(_ date: Date, toNearest minutes: Int, calendar: Calendar = .current) -> Date {
        guard minutes > 0 else { return date }
        let start = calendar.startOfDay(for: date)
        let elapsed = date.timeIntervalSince(start) / 60
        let step = Double(minutes)
        let snapped = (elapsed / step).rounded(.toNearestOrAwayFromZero) * step
        return start.addingTimeInterval(snapped * 60)
    }

    /// Local midnight to the next local midnight, including 23/25-hour days.
    public static func dayInterval(for date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: .day, for: date)!
    }

    private static func components(_ value: String, separator: Character, widths: [Int]) -> [Int]? {
        let fields = value.split(separator: separator, omittingEmptySubsequences: false)
        guard fields.count == widths.count else { return nil }
        var result: [Int] = []
        for (field, width) in zip(fields, widths) {
            guard field.utf8.count == width, field.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(field) else { return nil }
            result.append(number)
        }
        return result
    }

    public static func clock(from date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}
