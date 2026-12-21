import Foundation
import Security

/// The phone's half of syncing with Alignment Hub on the Mac. Works from the
/// shared services rather than `AppState`, so a background refresh can run it
/// with no UI alive.
@MainActor
public enum HubSync {
    public nonisolated static let refreshTask = AppIdentity.refreshTask
    /// Calendar is cheap to read, so each sync resends enough of it to pick up
    /// edits and new goal tags. Health is slower, so only its first sync is long.
    static let calendarDaysBack = 90
    static let calendarDaysAhead = 14
    static let healthDaysBack = 14
    static let firstHealthDaysBack = 365

    private static var running: Task<Void, Error>?

    /// One at a time; a second caller waits for the first one's result.
    static func run(
        storage: StorageService = .shared, calendar: CalendarService = .shared, health: HealthService = .shared
    ) async throws {
        if let running { return try await running.value }
        let task = Task { try await sync(storage: storage, calendar: calendar, health: health) }
        running = task
        defer { running = nil }
        try await task.value
    }

    /// Called by iOS when it decides to give the app some background time.
    public static func runInBackground() async {
        guard HubKeychain.load() != nil else { return }
        let storage = StorageService.shared, calendar = CalendarService.shared
        storage.flush()
        storage.initialize()
        calendar.initialize()
        calendar.setDisabledCalendarIds(storage.disabledCalendarIds)
        await HealthService.shared.connect(interactive: false)
        try? await run()
        storage.flush()
    }

    private static func sync(
        storage: StorageService, calendar: CalendarService, health: HealthService, isConfirming: Bool = false
    ) async throws {
        guard let key = HubKeychain.load() else { return }
        let today = Calendar.current.startOfDay(for: Date())
        func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today }

        var window: HubCalendarWindow?
        if calendar.canReadEvents {
            let start = day(-calendarDaysBack), end = day(calendarDaysAhead + 1)
            let events = calendar.getEvents(from: start, to: end)
            // Fills in whatever the app hasn't tagged. Not saved, so the fuller
            // tagger still gets its turn at these.
            let tags = await EventTagger(useLanguageModel: false).tag(
                events, goals: storage.getGoals(), existing: storage.getEventTags(), userTags: storage.getUserTags()
            )
            window = HubCalendarWindow(start: start, end: end, events: events.map {
                HubEvent(
                    id: $0.id, title: $0.title, start: $0.start, end: $0.end,
                    isAllDay: $0.effectiveAllDay, goalId: tags[$0.id]?.goalId
                )
            })
        }

        var healthDays: [HubHealthDay] = []
        // Never when disconnected: the simulator would hand back sample data.
        if health.isConnected {
            let back = storage.hubHasHealthHistory ? healthDaysBack : firstHealthDaysBack
            for offset in -back...0 {
                guard let snapshot = await health.snapshot(for: day(offset)) else { continue }
                let asleep = snapshot.sleepSegments?.filter { $0.stage != .awake } ?? []
                let summary = HubHealthDay(
                    day: DateKey.string(from: snapshot.date), sleepHours: snapshot.sleepHours,
                    sleepStart: asleep.map(\.start).min(), sleepEnd: asleep.map(\.end).max(),
                    steps: snapshot.steps, activeMinutes: snapshot.activeMinutes, heartRateAvg: snapshot.heartRateAvg
                )
                if !summary.isEmpty { healthDays.append(summary) }
            }
        }

        let decisions = storage.hubDecisions
        let reply = try await HubTransport.send(
            HubUpload(
                goals: storage.getGoals(), focus: "", calendar: window, health: healthDays,
                decisions: decisions, applied: storage.hubApplied, userTags: storage.getUserTags(),
                phone: HubPhone(
                    calendars: calendar.getCalendars().map { .init(id: $0.id, name: $0.name, isEnabled: $0.isEnabled) },
                    hasCalendar: calendar.canReadEvents, hasHealth: health.isConnected
                )
            ),
            key: key, to: try HubTransport.endpoint(host: storage.hubHost)
        )
        // Unpaired or re-paired while this was in flight.
        guard HubKeychain.load() == key else { return }
        if !healthDays.isEmpty { storage.hubHasHealthHistory = true }
        // Keep an answer given while this was in flight for the next sync.
        let unsent = storage.hubDecisions.filter { decisions[$0.key] == nil }
        storage.hubDecisions = unsent
        storage.hubProposals = reply.proposals.filter { unsent[$0.id] == nil }
        storage.lastHubSync = Date()
        if let days = reply.days {
            // Newest from the Mac, keeping older days it no longer sends.
            let cutoff = DateKey.string(from: day(-90))
            storage.hubDays = storage.hubDays.merging(days.map { ($0.day, $0) }) { $1 }.filter { $0.key >= cutoff }
        }

        // Sync once more so the Mac knows its changes landed. Best effort: if
        // this fails, the next sync tells it.
        if storage.apply(reply.changes), !isConfirming {
            calendar.setDisabledCalendarIds(storage.disabledCalendarIds)
            try? await sync(storage: storage, calendar: calendar, health: health, isConfirming: true)
        }
    }
}

/// The pairing key, readable after the first unlock so background syncs work,
/// and never copied to another device or a backup.
enum HubKeychain {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: AppIdentity.hub,
        kSecAttrAccount: "pairing-key",
    ]

    static func load() -> HubKey? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return HubKey(text: String(decoding: data, as: UTF8.self))
    }

    @discardableResult
    static func save(_ key: HubKey?) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard let key else { return true }
        let item = query.merging([
            kSecValueData: Data(key.text.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
