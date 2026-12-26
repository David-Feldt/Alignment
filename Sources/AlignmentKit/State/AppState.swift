import Foundation
#if os(iOS)
import FamilyControls
#endif
import Observation

/// The single observable store behind all four tabs.
@MainActor
@Observable
public final class AppState {
    let calendarService: CalendarService
    let healthService: HealthService
    private let screenTimeService: ScreenTimeService
    let storage: StorageService

    // MARK: - Observable state

    public private(set) var selectedDate = Date()
    public private(set) var goals: [Goal] = []
    public private(set) var selectedDayEvents: [CalendarEvent] = []
    public private(set) var calendars: [DeviceCalendarInfo] = []
    public private(set) var health: HealthSnapshot?
    public private(set) var appUsage: AppUsageData?
    public private(set) var history: [DailyHistoryPoint] = []
    /// Event id → the goal it serves, tagged on-device in the background.
    public private(set) var eventTags: [String: EventTag] = [:]
    private let tagger = EventTagger()
    private var taggingTask: Task<Void, Never>?
    /// Goal ideas the on-device model wrote for this user; see `GoalSuggester`.
    public private(set) var personalSuggestions: [Goal] = []
    public private(set) var isSuggestingGoals = false
    private var suggestionRun = 0

    /// True until the first-run flow is finished or skipped. Read in `init`
    /// rather than `initialize()` so the very first frame is the right screen.
    public private(set) var needsOnboarding: Bool

    public private(set) var isCalendarConnected = false
    public private(set) var isHealthConnected = false
    public private(set) var isScreenTimeConnected = false

    public private(set) var isLoading = false
    public private(set) var isSyncingHistory = false
    public var errorMessage: String?

    // Alignment Hub on the Mac; see AppState+Hub.
    public internal(set) var isHubPaired = false
    public internal(set) var isSyncingHub = false
    public internal(set) var lastHubSync: Date?
    public internal(set) var hubProposals: [HubProposal] = []
    /// Recent days' timing from the Mac, by day key.
    public internal(set) var hubDays: [String: HubDayTime] = [:]
    public internal(set) var hubError: String?
    public internal(set) var hubHost = ""

    public var planDate = AppState.defaultPlanDate()

    /// The evening hour from which the Plan tab opens on tomorrow instead of
    /// today, since there's little of today left to plan.
    static let planTomorrowFromHour = 20

    /// Today until the evening, then tomorrow.
    static func defaultPlanDate(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        guard calendar.component(.hour, from: now) >= planTomorrowFromHour else { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }

    /// Moves the Plan tab off a day that has already ended, as when the app
    /// is reopened the morning after. A future day the user picked is kept.
    public func refreshPlanDateIfPast(now: Date = Date()) {
        guard planDate < Calendar.current.startOfDay(for: now) else { return }
        planDate = Self.defaultPlanDate(now: now)
    }

    /// Per-date cache so the Plan tab's day pages don't refetch on every scroll.
    private var planEventsCache: [String: [CalendarEvent]] = [:]

    public init(
        calendarService: CalendarService = .shared,
        healthService: HealthService = .shared,
        screenTimeService: ScreenTimeService = .shared,
        storage: StorageService = .shared
    ) {
        self.calendarService = calendarService
        self.healthService = healthService
        self.screenTimeService = screenTimeService
        self.storage = storage
        self.needsOnboarding = !storage.hasCompletedOnboarding
    }

    public var isViewingToday: Bool {
        Calendar.current.isDateInToday(selectedDate)
    }

    /// The selected day's 24-hour split, built from the intervals actually
    /// loaded for it rather than from stored totals.
    public var selectedDayAllocation: DayAllocation {
        DayAllocation.measured(
            date: selectedDate,
            sleepSegments: health?.sleepSegments ?? [],
            sleepHours: health?.sleepHours,
            events: selectedDayEvents,
            sessions: appUsage?.sessions ?? [],
            phoneMinutes: appUsage?.totalScreenTimeMinutes
        )
    }

    /// The `days` days ending on the selected day, as 24-hour allocations. The
    /// selected day uses its live intervals; earlier days fall back to stored
    /// totals, which is all that survives once the day is over.
    public func allocations(days: Int = 14) -> [DayAllocation] {
        let selectedKey = DateKey.string(from: selectedDate)
        let upToSelected = history.filter { DateKey.string(from: $0.date) <= selectedKey }
        return upToSelected.suffix(days).map { point in
            DateKey.string(from: point.date) == selectedKey
                ? selectedDayAllocation
                : DayAllocation.fromTotals(point)
        }
    }

    public var isScreenTimeAvailable: Bool { screenTimeService.isAvailable }
    public private(set) var screenTimeStatus = ""
    public private(set) var isScreenTimeAuthorized = false

    // MARK: - Lifecycle

    public func initialize() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        storage.initialize()
        #if DEBUG
        // A first run picks its own goals in onboarding instead.
        if !needsOnboarding { storage.seedGoalsIfEmpty() }
        #endif
        goals = storage.getGoals()
        eventTags = storage.getEventTags()
        loadHubState()

        calendarService.initialize()
        calendarService.setDisabledCalendarIds(storage.disabledCalendarIds)
        isCalendarConnected = calendarService.isConnected

        // Best-effort, non-interactive connect so the dashboard shows real data
        // when it's already authorized — and "—" when it isn't — without
        // throwing a permission sheet at launch.
        isHealthConnected = await healthService.connect(interactive: false)
        await refreshScreenTimeState(interactive: false)

        await loadData(for: selectedDate)
        calendars = calendarService.getCalendars()

        // Show cached history immediately, then backfill in the background.
        history = HistoryService.getHistory(storage)
        Task { await syncHistory() }
        scheduleTagging(around: Date())
        hasLoaded = true
        // After this returns, since a sync waits for loading to finish.
        Task {
            await syncHub()
            await publishWidget()
        }
    }

    /// Until the first load, there's nothing here to give the widget.
    private var hasLoaded = false

    /// Called after a sync and on leaving the app, which covers edits made here.
    public func publishWidget() async {
        guard hasLoaded else { return }
        await WidgetPublisher.publish(storage: storage, calendar: calendarService, health: healthService)
    }

    public func refreshAll() async {
        await loadData(for: selectedDate)
    }

    /// The reload button: rereads this phone's data, then syncs with the Mac.
    /// Unlike the automatic sync, it says so when the Mac can't be reached.
    public func reload() async {
        await loadData(for: selectedDate)
        guard isHubPaired else { return }
        await syncHub(showingErrors: true)
        if let hubError { errorMessage = hubError }
    }

    // MARK: - Date navigation

    public func selectDate(_ date: Date) async {
        selectedDate = date
        await loadData(for: date)
    }

    public func goToPreviousDay() async {
        guard let previous = Calendar.current.date(byAdding: .day, value: -1, to: selectedDate) else { return }
        await selectDate(previous)
    }

    /// Forward navigation stops at today — the Plan tab owns the future.
    public func goToNextDay() async {
        guard canGoForward,
              let next = Calendar.current.date(byAdding: .day, value: 1, to: selectedDate) else { return }
        await selectDate(next)
    }

    public var canGoForward: Bool {
        selectedDate < Calendar.current.startOfDay(for: Date())
    }

    public func goToToday() async {
        guard !isViewingToday else { return }
        await selectDate(Date())
    }

    // MARK: - Loading

    private func loadData(for date: Date) async {
        isLoading = true
        defer { isLoading = false }

        selectedDayEvents = calendarService.getEvents(for: date)
        health = await healthService.snapshot(for: date)
        appUsage = screenTimeService.usage(for: date)

        if Calendar.current.isDateInToday(date) {
            HistoryService.saveTodaySnapshot(
                storage: storage,
                events: selectedDayEvents,
                health: health,
                appUsage: appUsage,
                connected: HistoryService.connectedSources(
                    calendar: calendarService,
                    health: healthService,
                    screenTime: screenTimeService
                )
            )
            history = HistoryService.getHistory(storage)
        }
    }

    private func syncHistory() async {
        isSyncingHistory = true
        defer { isSyncingHistory = false }
        await HistoryService.syncHistory(
            calendar: calendarService,
            health: healthService,
            screenTime: screenTimeService,
            storage: storage
        )
        history = HistoryService.getHistory(storage)
    }

    // MARK: - Connections

    public func connectCalendar() async {
        guard await calendarService.connect() else { return }
        isCalendarConnected = true
        calendarService.setDisabledCalendarIds(storage.disabledCalendarIds)
        calendars = calendarService.getCalendars()
        planEventsCache.removeAll()
        selectedDayEvents = calendarService.getEvents(for: selectedDate)
        await syncHistory()
    }

    public func connectHealth() async {
        guard await healthService.connect() else { return }
        isHealthConnected = true
        health = await healthService.snapshot(for: selectedDate)
        // Newly connected: backfill the days recorded before access was granted.
        await syncHistory()
    }

    public func connectScreenTime() async {
        await refreshScreenTimeState(interactive: true)
    }

    /// The monitor extension records thresholds while the app is in the
    /// background, so re-read them whenever the app or Review comes back.
    public func reloadScreenTime() async {
        appUsage = screenTimeService.usage(for: selectedDate)
        if isViewingToday { await syncHistory() }
    }

    #if os(iOS)
    public var screenTimeSelection: FamilyActivitySelection { screenTimeService.selection }

    public func setScreenTimeSelection(_ selection: FamilyActivitySelection) async {
        screenTimeService.setSelection(selection)
        await refreshScreenTimeState(interactive: false)
        appUsage = screenTimeService.usage(for: selectedDate)
        await syncHistory()
    }
    #endif

    private func refreshScreenTimeState(interactive: Bool) async {
        isScreenTimeConnected = await screenTimeService.connect(interactive: interactive)
        isScreenTimeAuthorized = screenTimeService.isAuthorized
        screenTimeStatus = screenTimeService.statusText
    }

    public func toggleCalendar(id: String, enabled: Bool) {
        var disabled = storage.disabledCalendarIds
        if enabled {
            disabled.removeAll { $0 == id }
        } else if !disabled.contains(id) {
            disabled.append(id)
        }
        storage.disabledCalendarIds = disabled
        calendarService.setDisabledCalendarIds(disabled)
        calendars = calendarService.getCalendars()
        planEventsCache.removeAll()
        selectedDayEvents = calendarService.getEvents(for: selectedDate)
    }

    public func openSystemSettings() {
        calendarService.openSettings()
    }

    // MARK: - Planning

    public func events(forPlanDate date: Date, forceRefresh: Bool = false) -> [CalendarEvent] {
        let key = DateKey.string(from: date)
        if !forceRefresh, let cached = planEventsCache[key] { return cached }
        let events = calendarService.getEvents(for: date)
        planEventsCache[key] = events
        return events
    }

    public func createCalendarEntry(
        on date: Date,
        title: String,
        startTime: String,
        endTime: String,
        category: String? = nil,
        details: String? = nil
    ) -> Bool {
        guard let start = DateKey.dateTime(on: date, clock: startTime),
              var end = DateKey.dateTime(on: date, clock: endTime) else { return false }
        // An end at or before the start runs past midnight (23:30–00:30).
        if end <= start, let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: end) {
            end = nextDay
        }
        var notes = ["Created by Alignment"]
        if let category { notes.append("Category: \(category)") }
        if let details, !details.isEmpty { notes.append("") ; notes.append(details) }
        let created = calendarService.createEvent(
            title: title,
            start: start,
            end: end,
            notes: notes.joined(separator: "\n")
        )
        guard created != nil else { return false }
        refreshEvents(for: date)
        return true
    }

    @discardableResult
    public func deleteCalendarEvent(_ event: CalendarEvent) -> Bool {
        guard calendarService.deleteEvent(event) else { return false }
        refreshEvents(for: event.start)
        return true
    }

    func refreshEvents(for date: Date) {
        planEventsCache[DateKey.string(from: date)] = nil
        if Calendar.current.isDate(date, inSameDayAs: selectedDate) {
            selectedDayEvents = calendarService.getEvents(for: selectedDate)
        }
    }

    /// True if an existing event's title already covers a plan block's — so a
    /// goal that's already on the calendar doesn't get scheduled twice.
    /// Normalizes away qualifiers ("daily", "morning", durations), then checks
    /// for an exact or containment match ("Reading" covers "Daily Reading").
    nonisolated static func eventCovers(block: String, eventTitle: String) -> Bool {
        let stopWords: Set<String> = [
            "daily", "weekly", "morning", "afternoon", "evening", "night",
            "my", "the", "a", "session", "time", "block",
        ]

        func normalize(_ text: String) -> String {
            let cleaned = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
            return String(cleaned)
                .split(separator: " ")
                .filter { word in
                    guard !stopWords.contains(String(word)) else { return false }
                    // Drop bare durations like "30" or "30m".
                    let digits = word.prefix { $0.isNumber }
                    return digits.isEmpty || digits.count != word.count && word.dropFirst(digits.count) != "m"
                }
                .joined(separator: " ")
        }

        let event = normalize(eventTitle)
        let candidate = normalize(block)
        guard !event.isEmpty, !candidate.isEmpty else { return false }
        return event == candidate || event.contains(candidate) || candidate.contains(event)
    }

    // MARK: - Tagging and local recommendations

    /// Tags the week before `date` through the week after, off the main path.
    /// A newer request cancels an older one still running.
    public func scheduleTagging(around date: Date) {
        taggingTask?.cancel()
        let events = eventWindow(around: date, before: 7, after: 7)
        taggingTask = Task { [weak self] in
            _ = await self?.tag(events)
        }
    }

    private func tag(_ events: [CalendarEvent]) async -> [String: EventTag] {
        let tags = await tagger.tag(
            events,
            goals: goals,
            existing: eventTags,
            userTags: storage.getUserTags()
        )
        guard !Task.isCancelled else { return tags }
        eventTags.merge(tags) { _, new in new }
        storage.saveEventTags(tags)
        return tags
    }

    private func eventWindow(around date: Date, before: Int, after: Int) -> [CalendarEvent] {
        (-before...after)
            .compactMap { Calendar.current.date(byAdding: .day, value: $0, to: date) }
            .flatMap { calendarService.getEvents(for: $0) }
    }

    /// The user's correction: every event with this title counts toward
    /// `goalId` (nil = none) from now on.
    public func setGoal(_ goalId: String?, for event: CalendarEvent) {
        let key = EventTag.titleKey(for: event.isGeneratedBlock ? String(event.title.dropFirst(4)) : event.title)
        storage.setUserTag(titleKey: key, goalId: goalId)
        let updated = eventTags.filter { $0.value.titleKey == key }.mapValues {
            EventTag(eventId: $0.eventId, titleKey: key, goalId: goalId, confidence: 1, source: .user)
        }
        eventTags.merge(updated) { _, new in new }
        eventTags[event.id] = EventTag(eventId: event.id, titleKey: key, goalId: goalId, confidence: 1, source: .user)
        storage.saveEventTags(eventTags)
    }

    /// Tags one event without making a rule for its title.
    func tagEvent(_ tag: EventTag) {
        eventTags[tag.eventId] = tag
        storage.saveEventTags([tag.eventId: tag])
    }

    public func goal(for event: CalendarEvent) -> Goal? {
        guard let id = eventTags[event.id]?.goalId else { return nil }
        return goals.first { $0.id == id }
    }

    /// Picks up what the Mac changed in storage, here or in the background.
    func reloadFromStorage() {
        let stored = storage.getGoals()
        if goals != stored {
            goals = stored
            scheduleTagging(around: Date())
        }
        eventTags = storage.getEventTags()
        calendarService.setDisabledCalendarIds(storage.disabledCalendarIds)
        let current = calendarService.getCalendars()
        if calendars != current {
            calendars = current
            planEventsCache.removeAll()
            selectedDayEvents = calendarService.getEvents(for: selectedDate)
        }
    }

    // MARK: - Goals

    public func saveGoal(_ goal: Goal) {
        storage.saveGoal(goal)
        goals = storage.getGoals()
        scheduleTagging(around: Date())
    }

    public func moveGoal(_ id: String, to index: Int) {
        Goal.moving(id, to: index, in: goals).forEach(storage.saveGoal)
        goals = storage.getGoals()
    }

    public func deleteGoal(id: String) {
        storage.deleteGoal(id: id)
        goals = storage.getGoals()
        scheduleTagging(around: Date())
    }

    /// Asks the on-device model for goals that fit this user. The last ideas
    /// stay up while new ones are written, and only the newest run's answer
    /// lands; with no model, or no usable answer, the list is left as it was.
    public func refreshPersonalSuggestions() async {
        guard GoalSuggester.isAvailable else { return }
        suggestionRun += 1
        let run = suggestionRun
        isSuggestingGoals = true
        defer { if run == suggestionRun { isSuggestingGoals = false } }

        let suggestions = await GoalSuggester.suggest(.init(
            goals: goals,
            eventTitles: recentEventTitles()
        ))
        guard run == suggestionRun, let suggestions else { return }
        personalSuggestions = suggestions
    }

    /// Titles of the last two weeks' real events, most frequent first, so a
    /// weekly class outranks a one-off.
    private func recentEventTitles(days: Int = 14) -> [String] {
        let today = Calendar.current.startOfDay(for: Date())
        guard let start = Calendar.current.date(byAdding: .day, value: -days, to: today) else { return [] }
        let titles = calendarService.getEvents(from: start, to: Date())
            .filter { !$0.isGeneratedBlock && !$0.effectiveAllDay }
            .map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let counts = Dictionary(titles.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }

    public func completeOnboarding() {
        storage.hasCompletedOnboarding = true
        needsOnboarding = false
    }

    #if DEBUG
    public func restartOnboarding() {
        needsOnboarding = true
    }
    #endif

    public func reseedTestGoals() {
        storage.reseedGoals()
        goals = storage.getGoals()
    }
}
