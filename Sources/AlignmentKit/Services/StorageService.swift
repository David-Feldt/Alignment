import Foundation

/// Local-only persistence.
/// Goals / history are JSON files in Application Support; small
/// scalar settings live in UserDefaults.
public final class StorageService: @unchecked Sendable {
    public static let shared = StorageService()

    private let defaults: UserDefaults
    private let directory: URL
    private let queue = DispatchQueue(label: "alignment.storage")

    private var goals: [String: Goal] = [:]
    private var history: [String: DailyHistoryPoint] = [:]
    private var eventTags: [String: EventTag] = [:]
    /// Title key → goal id the user picked (nil = "not a goal").
    private var userTags: [String: String?] = [:]
    /// Suggestions from the Mac, and answers it hasn't been told yet.
    var hubProposals: [HubProposal] = [] { didSet { persist(hubProposals, to: "hub_proposals.json") } }
    var hubDecisions: [String: Bool] = [:] { didSet { persist(hubDecisions, to: "hub_decisions.json") } }

    /// Changes from the Mac already made here, until it stops sending them.
    var hubApplied: [String] = [] { didSet { persist(hubApplied, to: "hub_applied.json") } }
    /// Recent days' timing from the Mac, by day key.
    var hubDays: [String: HubDayTime] = [:] { didSet { persist(hubDays, to: "hub_days.json") } }

    public init(defaults: UserDefaults = .standard, directory: URL? = nil) {
        self.defaults = defaults
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directory = base.appendingPathComponent("Alignment", isDirectory: true)
        }
    }

    public func initialize() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        goals = (load([String: StoredGoal].self, from: "goals.json") ?? [:]).compactMapValues(\.goal)
        history = load([String: DailyHistoryPoint].self, from: "history.json") ?? [:]
        eventTags = load([String: EventTag].self, from: "event_tags.json") ?? [:]
        userTags = load([String: String?].self, from: "user_tags.json") ?? [:]
        hubProposals = load([HubProposal].self, from: "hub_proposals.json") ?? []
        hubDecisions = load([String: Bool].self, from: "hub_decisions.json") ?? [:]
        hubApplied = load([String].self, from: "hub_applied.json") ?? []
        hubDays = load([String: HubDayTime].self, from: "hub_days.json") ?? [:]
    }

    // MARK: - Goals

    /// In the user's order.
    public func getGoals() -> [Goal] { Goal.inOrder(goals.values) }

    public func saveGoal(_ goal: Goal) {
        goals[goal.id] = goal
        persist(goals, to: "goals.json")
    }

    public func deleteGoal(id: String) {
        goals[id] = nil
        persist(goals, to: "goals.json")
    }

    /// Seeds the sample goals when the store is empty. Returns whether it did.
    @discardableResult
    public func seedGoalsIfEmpty() -> Bool {
        guard goals.isEmpty else { return false }
        MockData.goals().forEach { goals[$0.id] = $0 }
        persist(goals, to: "goals.json")
        return true
    }

    /// Dev/test helper: wipe goals and reload the sample set.
    public func reseedGoals() {
        goals.removeAll()
        MockData.goals().forEach { goals[$0.id] = $0 }
        persist(goals, to: "goals.json")
    }

    // MARK: - History

    public func saveHistoryPoint(_ point: DailyHistoryPoint) {
        history[DateKey.string(from: point.date)] = point
        persist(history, to: "history.json")
    }

    public func historyPoint(for date: Date) -> DailyHistoryPoint? {
        history[DateKey.string(from: date)]
    }

    /// The most recent `days` days that have a stored point, oldest first.
    public func historyRange(days: Int) -> [DailyHistoryPoint] {
        let today = Calendar.current.startOfDay(for: Date())
        return (0..<days)
            .compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
            .compactMap { historyPoint(for: $0) }
            .sorted { $0.date < $1.date }
    }

    // MARK: - Event tags

    public func getEventTags() -> [String: EventTag] { eventTags }

    public func saveEventTags(_ tags: [String: EventTag]) {
        eventTags.merge(tags) { _, new in new }
        persist(eventTags, to: "event_tags.json")
    }

    public func getUserTags() -> [String: String?] { userTags }

    public func setUserTag(titleKey: String, goalId: String?) {
        userTags[titleKey] = .some(goalId)
        persist(userTags, to: "user_tags.json")
    }

    // MARK: - Changes from the Mac

    /// Makes each change once. Returns whether any were new.
    func apply(_ changes: [HubChange]) -> Bool {
        let new = changes.filter { !hubApplied.contains($0.id) }
        for change in new {
            switch change.action {
            case .saveGoal(let goal): saveGoal(goal)
            case .deleteGoal(let id): deleteGoal(id: id)
            // Focus is no longer kept; an older Mac may still send one.
            case .setFocus: break
            case .tagTitle(let key, let goalId):
                setUserTag(titleKey: key, goalId: goalId)
                saveEventTags(eventTags.filter { $0.value.titleKey == key }.mapValues {
                    EventTag(eventId: $0.eventId, titleKey: key, goalId: goalId, confidence: 1, source: .user)
                })
            case .setCalendar(let id, let isEnabled):
                disabledCalendarIds = disabledCalendarIds.filter { $0 != id } + (isEnabled ? [] : [id])
            }
        }
        hubApplied = changes.map(\.id)
        return !new.isEmpty
    }

    // MARK: - Settings

    public var disabledCalendarIds: [String] {
        get { defaults.stringArray(forKey: "disabled_calendar_ids") ?? [] }
        set { defaults.set(newValue, forKey: "disabled_calendar_ids") }
    }

    public var lastHistorySyncDate: Date? {
        get { defaults.object(forKey: "last_history_sync") as? Date }
        set { defaults.set(newValue, forKey: "last_history_sync") }
    }

    var lastHubSync: Date? {
        get { defaults.object(forKey: "last_hub_sync") as? Date }
        set { defaults.set(newValue, forKey: "last_hub_sync") }
    }

    var hubHost: String {
        get { defaults.string(forKey: "hub_host") ?? "" }
        set { defaults.set(newValue, forKey: "hub_host") }
    }

    /// Whether the Mac already has the long first run of Health data.
    var hubHasHealthHistory: Bool {
        get { defaults.bool(forKey: "hub_has_health_history") }
        set { defaults.set(newValue, forKey: "hub_has_health_history") }
    }

    /// Where the Mac said to leave messages when it can't be reached.
    var hubMailbox: String? {
        get { defaults.string(forKey: "hub_mailbox") }
        set { defaults.set(newValue, forKey: "hub_mailbox") }
    }

    var hubMailed: HubMailed? {
        get { defaults.data(forKey: "hub_mailed").flatMap { try? JSONDecoder().decode(HubMailed.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "hub_mailed") }
    }

    /// The last upload's number, and the newest reply's.
    var hubUploadSequence: Int {
        get { defaults.integer(forKey: "hub_upload_sequence") }
        set { defaults.set(newValue, forKey: "hub_upload_sequence") }
    }
    var hubReplySequence: Int {
        get { defaults.integer(forKey: "hub_reply_sequence") }
        set { defaults.set(newValue, forKey: "hub_reply_sequence") }
    }

    /// For pairing with another Mac, or none.
    func forgetHubMailbox() {
        hubMailbox = nil
        hubMailed = nil
        hubReplySequence = 0
    }

    /// Set once the first-run flow is finished or skipped. Anyone who already
    /// has a goals file predates onboarding, so they count as done too.
    public var hasCompletedOnboarding: Bool {
        get {
            defaults.bool(forKey: "has_completed_onboarding")
                || FileManager.default.fileExists(atPath: directory.appendingPathComponent("goals.json").path)
        }
        set { defaults.set(newValue, forKey: "has_completed_onboarding") }
    }

    /// Waits for pending writes to land.
    ///
    /// Writes are queued off the caller's thread so a 90-day history sync
    /// doesn't stall the UI, which means a write is not yet on disk when the
    /// call returns. Call this before anything that depends on the file being
    /// readable — app backgrounding, or a test reading through a second
    /// instance.
    public func flush() {
        queue.sync {}
    }

    // MARK: - File IO

    private func load<T: Decodable>(_ type: T.Type, from filename: String) -> T? {
        let url = directory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private func persist<T: Encodable>(_ value: T, to filename: String) {
        let url = directory.appendingPathComponent(filename)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        queue.async { try? data.write(to: url, options: .atomic) }
    }
}

/// One saved goal, or nothing if it was a tallied goal that's no longer
/// supported. Any other decoding failure still fails the whole file.
private struct StoredGoal: Decodable {
    let goal: Goal?

    init(from decoder: Decoder) throws {
        do {
            goal = try Goal(from: decoder)
        } catch is Goal.Retired {
            goal = nil
        }
    }
}
