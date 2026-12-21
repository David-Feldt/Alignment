import Foundation

/// Builds and maintains the rolling daily history that feeds the trends view
/// and the last-30-days block of the `/analyze` prompt.
public enum HistoryService {
    public static let maxHistoryDays = 90

    /// Snapshots today from the data already loaded on the dashboard, so the
    /// current day stays current without a second round of queries.
    public static func saveTodaySnapshot(
        storage: StorageService,
        events: [CalendarEvent],
        health: HealthSnapshot?,
        appUsage: AppUsageData?,
        connected: Set<HistorySource>,
        date: Date = Date()
    ) {
        storage.saveHistoryPoint(makePoint(
            date: date,
            events: events,
            health: health,
            appUsage: appUsage,
            connected: connected
        ))
    }

    /// Backfills any day whose stored point predates a source connecting, asking
    /// each source for that day. A source that can't answer returns nil and the
    /// gap stays nil — on iOS that's screen time in every release build, so the
    /// phone band is empty rather than invented.
    public static func syncHistory(
        calendar: CalendarService,
        health: HealthService,
        screenTime: ScreenTimeService,
        storage: StorageService,
        days: Int = maxHistoryDays,
        now: Date = Date()
    ) async {
        let connected = connectedSources(calendar: calendar, health: health, screenTime: screenTime)
        let today = Calendar.current.startOfDay(for: now)
        // Once Screen Time is connected it's the only source of phone minutes;
        // anything stored that it can't account for came from elsewhere
        // (sample data in a DEBUG build) and is dropped rather than carried.
        let screenTimeAuthoritative = connected.contains(.screenTime)
        for offset in 0..<days {
            guard let day = Calendar.current.date(byAdding: .day, value: -offset, to: today) else { continue }
            let usage = screenTime.usage(for: day)
            let existing = storage.historyPoint(for: day)
            let staleScreenTime = screenTimeAuthoritative && usage == nil && existing?.screenTimeMinutes != nil
            // Today is always refreshed; a past day only when a source has
            // connected since it was written, or its phone minutes are stale.
            if offset > 0,
               let existing,
               !needsRefresh(existing, connected: connected),
               !staleScreenTime {
                continue
            }

            let events = calendar.getEvents(for: day)
            let snapshot = await health.snapshot(for: day)
            let keepStored = !screenTimeAuthoritative

            storage.saveHistoryPoint(makePoint(
                date: day,
                events: events,
                health: snapshot,
                appUsage: usage,
                connected: connected,
                fallbackScreenTimeMinutes: keepStored ? existing?.screenTimeMinutes : nil,
                fallbackUnlockCount: keepStored ? existing?.unlockCount : nil,
                fallbackTopApps: keepStored ? existing?.topApps : nil
            ))
        }
        storage.lastHistorySyncDate = now
    }

    public static func connectedSources(
        calendar: CalendarService,
        health: HealthService,
        screenTime: ScreenTimeService
    ) -> Set<HistorySource> {
        var sources: Set<HistorySource> = []
        if calendar.isConnected { sources.insert(.calendar) }
        if health.isConnected { sources.insert(.health) }
        if screenTime.isConnected { sources.insert(.screenTime) }
        return sources
    }

    /// Whether a stored day should be fetched again.
    ///
    /// Without this, connecting a source only ever affects days from that point
    /// on: grant Health today and every past day keeps whatever it was written
    /// with — nothing at all in a release build, or sample data in a DEBUG one.
    /// A day is refetched when any source is connected now that wasn't when the
    /// day was recorded. Points written before provenance was tracked have no
    /// recorded set, so they're refreshed once and then carry one.
    static func needsRefresh(_ point: DailyHistoryPoint, connected: Set<HistorySource>) -> Bool {
        guard let recorded = point.sources else { return !connected.isEmpty }
        return !connected.subtracting(recorded).isEmpty
    }

    public static func getHistory(_ storage: StorageService, days: Int = maxHistoryDays) -> [DailyHistoryPoint] {
        storage.historyRange(days: days)
    }

    private static func makePoint(
        date: Date,
        events: [CalendarEvent],
        health: HealthSnapshot?,
        appUsage: AppUsageData?,
        connected: Set<HistorySource>,
        fallbackScreenTimeMinutes: Int? = nil,
        fallbackUnlockCount: Int? = nil,
        fallbackTopApps: [String: Int]? = nil
    ) -> DailyHistoryPoint {
        // All-day events would swamp the hours total, so they're excluded.
        let timed = events.filter { !$0.effectiveAllDay }
        let calendarHours = timed.reduce(0.0) { $0 + $1.duration } / 3600

        return DailyHistoryPoint(
            date: date,
            sleepHours: health?.sleepHours,
            steps: health?.steps,
            activeMinutes: health?.activeMinutes,
            screenTimeMinutes: appUsage?.totalScreenTimeMinutes ?? fallbackScreenTimeMinutes,
            unlockCount: appUsage?.unlockCount ?? fallbackUnlockCount,
            topApps: appUsage.map { Dictionary(uniqueKeysWithValues: $0.topApps.map { ($0.name, $0.minutes) }) }
                ?? fallbackTopApps,
            calendarHours: (calendarHours * 10).rounded() / 10,
            calendarEventCount: timed.count,
            recordedSources: connected.map(\.rawValue).sorted()
        )
    }
}
