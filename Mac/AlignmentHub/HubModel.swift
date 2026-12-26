import AlignmentKit
import AppKit
import EventKit
import HubKit
import Observation
import ServiceManagement
import SwiftUI

@MainActor
@Observable
final class HubModel {
    // Time
    private(set) var today: DayTime?
    /// The day on the Time page. Nil follows today past midnight.
    private(set) var pickedDay: Date?
    private(set) var picked: DayTime?
    /// The last 30 days, oldest first.
    private(set) var days: [DayTime] = []

    /// Shows made-up data and touches nothing real: set `ALIGNMENT_HUB_DEMO=1`.
    static let isDemo = ProcessInfo.processInfo.environment["ALIGNMENT_HUB_DEMO"] == "1"

    private var appPurposeOverrides: [String: String] = isDemo ? [:] : UserDefaults.standard.dictionary(forKey: "app_purpose_overrides") as? [String: String] ?? [:]

    // Calendar
    private(set) var week: DateInterval
    private(set) var weekEvents: [HubEvent] = []
    private(set) var canEditCalendar = false
    private(set) var macCalendars: [DeviceCalendarInfo] = []

    // Goals
    private(set) var goals: [Goal] = []
    private(set) var proposals: [HubProposal] = []

    // Devices
    private(set) var phone: HubPhone?
    private(set) var waitingChanges = 0
    private(set) var lastCollect: Date?
    private(set) var lastSync: Date?
    private(set) var historySince: Date?
    private(set) var hasAccess = true
    private(set) var collectProblem: String?
    private(set) var syncProblem: String?
    private(set) var lastServerCopy: Date?
    private(set) var serverCopyProblem: String?
    private(set) var lastMailbox: Date?
    private(set) var mailboxProblem: String?
    private(set) var isCollecting = false
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled

    // Fitbit
    private(set) var isFitbitConnected = !isDemo && GoogleHealth.loadAccount()?.refreshToken != nil
    private(set) var isConnectingFitbit = false
    private(set) var lastFitbit: Date?
    private(set) var fitbitProblem: String?

    // Private Press
    private(set) var isPressConnected = !isDemo && PrivatePress.loadConnection() != nil
    private(set) var isSendingPress = false
    private(set) var lastPress: Date?
    private(set) var pressProblem: String?

    /// The result of the last thing the user did, shown until they dismiss it.
    var message: String?

    @ObservationIgnored private var store: HubStore?
    @ObservationIgnored private var calendar: MacCalendar?
    @ObservationIgnored private var server: SyncServer?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var calendarRefresh: Task<Void, Never>?

    var needsAttention: Bool { !hasAccess || collectProblem != nil || syncProblem != nil }

    init() {
        week = Calendar.current.dateInterval(of: .weekOfYear, for: Date()) ?? DateKey.dayInterval(for: Date())
        if Self.isDemo {
            startDemo()
            return
        }
        do {
            let store = try HubStore()
            self.store = store
            calendar = MacCalendar(store: store)
            let server = SyncServer(store: store, purpose: { ActivityPurpose.chosen(for: $0, in: .standard) }) { [weak self] problem in
                Task { @MainActor in
                    self?.syncProblem = problem
                    // New goals or tags change which events count toward what.
                    self?.refreshCalendar()
                }
            }
            self.server = server
            try server.start(key: SyncServer.key())
        } catch {
            syncProblem = error.localizedDescription
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshCalendar() }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.collect()
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
    }

    /// A fresh store of sample data in a temporary folder, with no collecting, sync or calendar.
    private func startDemo() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Alignment Hub demo", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        do {
            let store = try HubStore(directory: folder)
            try HubDemo.seed(store)
            Report.copiedNames = HubDemo.phoneNames
            self.store = store
        } catch {
            collectProblem = error.localizedDescription
        }
        refresh()
        // A weekday shows more of the sample.
        var day = Date()
        while Calendar.current.isDateInWeekend(day) { day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day }
        pickDay(day)
    }

    // MARK: - Loading

    func collect() async {
        guard let store, !isCollecting, !Self.isDemo else { return }
        isCollecting = true
        defer { isCollecting = false }
        hasAccess = Collector().hasAccess
        if hasAccess {
            await Task.detached { _ = Collector().collect(into: store) }.value
        }
        try? await calendar?.collect()
        // Already saved as `fitbitProblem` when it fails.
        try? await GoogleHealth.sync(into: store)
        // After Fitbit, so a morning's sleep goes out in the same pass. Saved as `pressProblem`.
        try? await PrivatePress.sync(into: store, purpose: purposeSnapshot)
        // Last, so the copy has everything above. Saved as `snapshotProblem`.
        let overrides = appPurposeOverrides
        if let key = try? SyncServer.key() {
            // Before the copy, so that has what the phone left here too.
            let purposes = purposeSnapshot
            let tookUpload = await Task.detached { await Mailbox.sync(store, key: key, purpose: purposes) }.value
            // New goals or tags change which events count toward what.
            if tookUpload { try? await calendar?.collect() }
        }
        await Task.detached { await ServerCopy.send(store, purposeOverrides: overrides) }.value
        refresh()
    }

    /// Waits a moment, because calendar changes arrive in bursts.
    private func refreshCalendar() {
        calendarRefresh?.cancel()
        refresh()
        calendarRefresh = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            try? await calendar?.collect()
            refresh()
        }
    }

    func refresh() {
        guard let store else { return }
        let report = Report(store), now = Date()
        lastCollect = store.date(.lastCollect)
        lastSync = store.date(.lastSync)
        collectProblem = store.value(.collectProblem)
        lastFitbit = store.date(.lastFitbit)
        fitbitProblem = isFitbitConnected ? store.value(.fitbitProblem) : nil
        lastPress = store.date(.lastPress)
        lastServerCopy = store.date(.lastSnapshot)
        serverCopyProblem = serverCopyDestination == nil ? nil : store.value(.snapshotProblem)
        lastMailbox = store.date(.lastMailbox)
        mailboxProblem = mailboxHost == nil ? nil : store.value(.mailboxProblem)
        pressProblem = isPressConnected ? store.value(.pressProblem) : nil
        historySince = store.firstSession()

        let start = Calendar.current.date(byAdding: .day, value: -29, to: now) ?? now
        days = Report.days(from: start, through: now).compactMap { try? report.time(on: $0, now: now) }
        today = days.last
        loadPicked()

        goals = store.goals
        proposals = (try? store.pendingProposals()) ?? []
        phone = store.phone
        waitingChanges = store.pendingChanges.count
        canEditCalendar = calendar?.canEdit ?? false
        macCalendars = canEditCalendar ? calendar?.service.getCalendars() ?? [] : []
        loadWeek()
    }

    var mailboxHost: String? { Self.isDemo ? nil : Mailbox.address?.host }
    var serverCopyDestination: String? { Self.isDemo ? nil : ServerCopy.destination }

    // MARK: - Time

    func purpose(_ app: String) -> ActivityPurpose {
        appPurposeOverrides[app].flatMap(ActivityPurpose.init(rawValue:)) ?? ActivityPurpose.suggested(for: app)
    }

    /// The user's app purposes as they are now, for work off the main actor.
    private var purposeSnapshot: @Sendable (String) -> ActivityPurpose {
        let overrides = appPurposeOverrides
        return { overrides[$0].flatMap(ActivityPurpose.init(rawValue:)) ?? ActivityPurpose.suggested(for: $0) }
    }

    func color(_ app: String, on device: Device) -> Color { purpose(app).color(on: device) }

    func setPurpose(_ purpose: ActivityPurpose?, for app: String) {
        appPurposeOverrides[app] = purpose?.rawValue
        if !Self.isDemo { UserDefaults.standard.set(appPurposeOverrides, forKey: "app_purpose_overrides") }
    }

    var day: Date { pickedDay ?? Calendar.current.startOfDay(for: Date()) }
    var canGoBack: Bool { historySince.map { day > $0 } ?? false }
    var canGoForward: Bool { pickedDay != nil }

    func pickDay(_ date: Date) {
        let start = Calendar.current.startOfDay(for: date)
        pickedDay = start >= Calendar.current.startOfDay(for: Date()) ? nil : start
        loadPicked()
    }

    func moveDay(by days: Int) {
        Calendar.current.date(byAdding: .day, value: days, to: day).map(pickDay)
    }

    private func loadPicked() {
        picked = days.first { $0.day.start == day } ?? store.flatMap { try? Report($0).time(on: day) }
    }

    // MARK: - Calendar

    func moveWeek(by weeks: Int) {
        guard let date = Calendar.current.date(byAdding: .weekOfYear, value: weeks, to: week.start) else { return }
        showWeek(of: date)
    }

    func showWeek(of date: Date) {
        week = Calendar.current.dateInterval(of: .weekOfYear, for: date) ?? week
        loadWeek()
    }

    private func loadWeek() { weekEvents = (try? store?.events(in: week)) ?? [] }

    func connectCalendar() async {
        guard !Self.isDemo else { message = "Not in the demo."; return }
        guard let calendar else { return }
        // macOS only asks once; after that it's a switch in System Settings.
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            await calendar.service.connect()
        } else {
            openPrivacySettings("Privacy_Calendars")
        }
        await reloadCalendar()
    }

    /// Returns whether it was added.
    func addBlock(_ title: String, start: Date, end: Date, goalId: String?) async -> Bool {
        let notes = BlockNotes.make(goalId: goalId)
        guard calendar?.service.createEvent(title: title, start: start, end: end, notes: notes) != nil else {
            message = "Couldn't add that to your calendar."
            return false
        }
        await reloadCalendar()
        return true
    }

    func move(_ event: HubEvent, start: Date, end: Date) async {
        if calendar?.service.updateEvent(event.calendarEvent, start: start, end: end) != true {
            message = "Couldn't move \"\(event.displayTitle)\". Its calendar may be read-only."
        }
        await reloadCalendar()
    }

    func delete(_ event: HubEvent) async {
        if calendar?.service.deleteEvent(event.calendarEvent) != true {
            message = "Couldn't delete \"\(event.displayTitle)\". Its calendar may be read-only."
        }
        await reloadCalendar()
    }

    /// Every event with this title counts toward the goal, on both devices.
    func setGoal(_ goalId: String?, for event: HubEvent) async {
        change(.tagTitle(key: EventTag.titleKey(for: event.displayTitle), goalId: goalId))
        await reloadCalendar()
    }

    func toggleMacCalendar(_ id: String, isEnabled: Bool) async {
        guard let store, let calendar else { return }
        let disabled = store.disabledCalendars.filter { $0 != id } + (isEnabled ? [] : [id])
        try? store.setDisabledCalendars(disabled)
        calendar.service.setDisabledCalendarIds(disabled)
        await reloadCalendar()
    }

    private func reloadCalendar() async {
        calendarRefresh?.cancel()
        try? await calendar?.collect()
        refresh()
    }

    // MARK: - Goals, and everything else the phone keeps

    func saveGoal(_ goal: Goal) {
        var goal = goal
        // It may have been moved in the list while its form was open.
        if let current = goals.first(where: { $0.id == goal.id }) { goal.position = current.position }
        change(.saveGoal(goal))
        refreshCalendar()
    }

    func moveGoal(_ id: String, to index: Int) {
        for goal in Goal.moving(id, to: index, in: goals) { change(.saveGoal(goal)) }
        refresh()
    }

    func deleteGoal(_ id: String) {
        change(.deleteGoal(id: id))
        refreshCalendar()
    }

    func togglePhoneCalendar(_ id: String, isEnabled: Bool) {
        change(.setCalendar(id: id, isEnabled: isEnabled))
        refresh()
    }

    private func change(_ action: HubChange.Action) {
        do { try store?.record(action) } catch { message = "Couldn't save that: \(error.localizedDescription)" }
    }

    func accept(_ proposal: HubProposal) async {
        if let block = proposal.block {
            guard await addBlock(block.title, start: block.start, end: block.end, goalId: block.goalId) else { return }
        } else if let change = proposal.goal {
            if let id = change.goalId {
                guard let goal = goals.first(where: { $0.id == id }) else {
                    message = "That goal no longer exists."
                    return answer(proposal, accepted: false)
                }
                saveGoal(change.applied(to: goal))
            } else {
                saveGoal(proposal.newGoal(change))
            }
        }
        answer(proposal, accepted: true)
    }

    func decline(_ proposal: HubProposal) { answer(proposal, accepted: false) }

    private func answer(_ proposal: HubProposal, accepted: Bool) {
        try? store?.answer(proposal.id, accepted: accepted)
        refresh()
    }

    // MARK: - Settings

    func openPrivacySettings(_ pane: String = "Privacy_AllFiles") {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    func copyPairingKey() {
        guard !Self.isDemo else { message = "Not in the demo."; return }
        guard let key = try? SyncServer.key() else { return }
        // Universal Clipboard needs it shared; keep it out of clipboard histories.
        let item = NSPasteboardItem()
        item.setString(key.text, forType: .string)
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    func resetPairingKey() {
        guard !Self.isDemo else { message = "Not in the demo."; return }
        do {
            try server?.start(key: SyncServer.key(reset: true))
            syncProblem = nil
        } catch {
            syncProblem = error.localizedDescription
        }
    }

    /// Uses the Google Cloud client bundled at build time, or asks for its
    /// credentials file, signs in through the browser, then reads Fitbit's history.
    func connectFitbit() async {
        guard !Self.isDemo else { message = "Not in the demo."; return }
        var file = Bundle.main.url(forResource: "google-client", withExtension: "json")
        if file == nil {
            let panel = NSOpenPanel()
            panel.message = "Choose the credentials file of your Google Cloud OAuth client (Desktop app)."
            panel.allowedContentTypes = [.json]
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            if panel.runModal() == .OK { file = panel.url }
        }
        guard let url = file else { return }
        isConnectingFitbit = true
        defer { isConnectingFitbit = false }
        do {
            let account = try GoogleHealth.Account(credentialsFile: Data(contentsOf: url))
            let signedIn = try await GoogleHealth.signIn(account) { link in
                DispatchQueue.main.async { NSWorkspace.shared.open(link) }
            }
            guard GoogleHealth.save(signedIn) else { throw GoogleHealth.Problem("Couldn't save the Fitbit sign-in to the Keychain.") }
            isFitbitConnected = true
            NSApp.activate(ignoringOtherApps: true)
            if let store { try await GoogleHealth.sync(into: store) }
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    func disconnectFitbit() {
        GoogleHealth.save(nil)
        try? store?.clearFitbit()
        isFitbitConnected = false
        refresh()
    }

    /// Takes the code copied from Private Press's Settings, then sends today's summary.
    func connectPress() async {
        guard !Self.isDemo else { message = "Not in the demo."; return }
        do {
            let code = NSPasteboard.general.string(forType: .string) ?? ""
            guard code.contains("ppc_") else {
                throw PrivatePress.Problem("Copy the code from Private Press first: Settings → Alignment Hub → Connect.")
            }
            let connection = try PrivatePress.Connection(code: code)
            guard PrivatePress.save(connection) else { throw PrivatePress.Problem("Couldn't save the Private Press code to the Keychain.") }
            isPressConnected = true
            try? store?.setValue(nil, for: .pressSent)
            await sendPress()
        } catch {
            message = error.localizedDescription
        }
    }

    /// Sends today's summary now, even if it hasn't changed.
    func sendPress() async {
        guard let store, !isSendingPress else { return }
        isSendingPress = true
        defer { isSendingPress = false }
        try? store.setValue(nil, for: .pressSent)
        try? await PrivatePress.sync(into: store, purpose: purposeSnapshot)
        refresh()
    }

    func disconnectPress() {
        if let store { try? PrivatePress.disconnect(store) } else { PrivatePress.save(nil) }
        isPressConnected = false
        refresh()
    }

    func copyClaudeCommand() {
        let server = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/AlignmentMCP").path
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("claude mcp add --scope user alignment -- \"\(server)\"", forType: .string)
    }

    func setOpensAtLogin(_ on: Bool) {
        guard !Self.isDemo else { message = "Not in the demo."; return }
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

extension HubEvent {
    var key: String { "\(id) \(start.timeIntervalSince1970)" }
    /// Written by the planner, which marks its blocks with a prefix.
    var isPlanned: Bool { title.hasPrefix("[>] ") }
    var displayTitle: String { isPlanned ? String(title.dropFirst(4)) : title }
    var calendarEvent: CalendarEvent { CalendarEvent(id: id, title: title, start: start, end: end, isAllDay: isAllDay) }
}
