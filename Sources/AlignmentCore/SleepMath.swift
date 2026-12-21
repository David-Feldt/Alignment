import Foundation

/// The sleep reasoning behind `HealthService`, kept free of HealthKit so it can
/// be tested on any platform. `HealthService` fetches raw samples and hands
/// them here; everything that decides what counts as sleep lives in this file.
public enum SleepMath {
    /// HealthKit's published `HKCategoryValueSleepAnalysis` raw values. Mapped
    /// by number rather than by enum so this stays testable off-device.
    public static func stage(forSleepAnalysisValue value: Int) -> SleepSegment.Stage? {
        switch value {
        case 0: return .inBed
        case 1: return .light      // asleepUnspecified
        case 2: return .awake
        case 3: return .light      // asleepCore
        case 4: return .deep       // asleepDeep
        case 5: return .rem        // asleepREM
        default: return nil
        }
    }

    /// A night belongs to the day you wake up, so the window runs 6pm the
    /// previous evening through 6pm on `date`.
    public static func window(for date: Date, calendar: Calendar = .current) -> DateInterval {
        let end = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: date)!
        let previousDay = calendar.date(byAdding: .day, value: -1, to: date)!
        let start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: previousDay)!
        return DateInterval(
            start: start,
            end: end
        )
    }

    /// Trims segments to the window and drops those outside it. A sample that
    /// straddles a boundary is clipped rather than dropped, so a night that
    /// started before 6pm still contributes the part inside the window.
    public static func clip(_ segments: [SleepSegment], to window: DateInterval) -> [SleepSegment] {
        segments.compactMap { segment in
            let start = max(segment.start, window.start)
            let end = min(segment.end, window.end)
            guard start < end else { return nil }
            return SleepSegment(start: start, end: end, stage: segment.stage)
        }
    }

    /// Resolves what the samples actually claim about sleep.
    ///
    /// An Apple Watch reports real stages (core/deep/REM); an iPhone alone, and
    /// many third-party apps, only ever write `inBed`. Treating `inBed` as
    /// sleep whenever it appears would inflate a staged night with the bed time
    /// wrapped around it; ignoring it outright would report zero sleep for
    /// everyone without a watch. So staged samples win when present, and
    /// `inBed` is the fallback when they're the only signal.
    public static func resolve(_ segments: [SleepSegment]) -> [SleepSegment] {
        let staged = segments.filter { $0.stage.isAsleep }
        guard staged.isEmpty else {
            return segments.filter { $0.stage != .inBed }
        }
        return segments.map { segment in
            segment.stage == .inBed
                ? SleepSegment(start: segment.start, end: segment.end, stage: .light)
                : segment
        }
    }

    /// Total time asleep, in hours, rounded to one decimal.
    ///
    /// Overlapping samples are merged first: a watch and a sleep-tracking app
    /// both recording the same night would otherwise sum to double the sleep
    /// actually had. Returns nil when nothing was recorded, which the UI shows
    /// as "—" rather than as zero hours of sleep.
    public static func totalAsleepHours(_ segments: [SleepSegment]) -> Double? {
        let asleep = segments.filter { $0.stage.isAsleep }
        guard !asleep.isEmpty else { return nil }
        let seconds = merged(asleep).reduce(0) { $0 + $1.duration }
        return (seconds / 3600 * 10).rounded() / 10
    }

    /// Merges overlapping or touching intervals into a flat, non-overlapping set.
    public static func merged(_ segments: [SleepSegment]) -> [DateInterval] {
        let sorted = segments
            .map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
            .sorted { $0.start < $1.start }
        guard var current = sorted.first else { return [] }

        var result: [DateInterval] = []
        for interval in sorted.dropFirst() {
            if interval.start <= current.end {
                current.end = max(current.end, interval.end)
            } else {
                result.append(current)
                current = interval
            }
        }
        result.append(current)
        return result
    }

    /// The full pipeline: clip to the night's window, resolve staged vs in-bed,
    /// and report the segments plus the merged total.
    public static func nightlySleep(
        from segments: [SleepSegment],
        for date: Date,
        calendar: Calendar = .current
    ) -> (segments: [SleepSegment], hours: Double?) {
        let resolved = resolve(clip(segments, to: window(for: date, calendar: calendar)))
        return (resolved, totalAsleepHours(resolved))
    }
}
