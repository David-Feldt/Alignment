import Foundation

/// Syncing with Alignment Hub on the Mac, and answering what it proposes.
extension AppState {
    /// Called whenever the app comes forward; quiet if the Mac isn't around.
    public func syncHub(showingErrors: Bool = false) async {
        guard isHubPaired, !isLoading else { return }
        isSyncingHub = true
        defer { isSyncingHub = false }
        do {
            try await HubSync.run(storage: storage, calendar: calendarService, health: healthService)
            hubError = nil
        } catch {
            if showingErrors { hubError = error.localizedDescription }
        }
        loadHubState()
        reloadFromStorage()
    }

    public func pairHub(with text: String) async {
        guard let key = HubKey(text: text) else {
            hubError = HubError.badKey.localizedDescription
            return
        }
        guard HubKeychain.save(key) else {
            hubError = "Couldn't save the pairing key."
            return
        }
        // It may be a different Mac, which needs the long first sync.
        storage.hubHasHealthHistory = false
        storage.forgetHubMailbox()
        loadHubState()
        await syncHub(showingErrors: true)
    }

    public func unpairHub() {
        HubKeychain.save(nil)
        storage.hubProposals = []
        storage.hubDecisions = [:]
        storage.lastHubSync = nil
        storage.hubDays = [:]
        storage.hubHost = ""
        storage.forgetHubMailbox()
        WidgetMailbox.save(nil)
        hubError = nil
        loadHubState()
    }

    func loadHubState() {
        hubHost = storage.hubHost
        isHubPaired = HubKeychain.load() != nil
        hubProposals = storage.hubProposals
        lastHubSync = storage.lastHubSync
        hubDays = storage.hubDays
    }

    public func saveHubHost(_ text: String) async {
        do {
            storage.hubHost = try HubTransport.normalizedHost(text)
            hubError = nil
            loadHubState()
            await syncHub(showingErrors: true)
        } catch {
            hubError = error.localizedDescription
        }
    }

    /// Does what was proposed, or leaves it pending and says why it couldn't.
    public func accept(_ proposal: HubProposal) async {
        if let block = proposal.block {
            guard block.end > Date() else {
                errorMessage = "That time has already passed."
                await answer(proposal, accepted: false)
                return
            }
            guard addToCalendar(block) else {
                errorMessage = "Couldn't add that to your calendar. Check calendar access in Settings."
                return
            }
        } else if let change = proposal.goal {
            if let id = change.goalId {
                guard let goal = goals.first(where: { $0.id == id }) else {
                    errorMessage = "That goal no longer exists."
                    await answer(proposal, accepted: false)
                    return
                }
                saveGoal(change.applied(to: goal))
            } else {
                saveGoal(proposal.newGoal(change))
            }
        }
        await answer(proposal, accepted: true)
    }

    public func decline(_ proposal: HubProposal) async {
        await answer(proposal, accepted: false)
    }

    /// Saved first, so an answer given away from home still reaches the Mac.
    private func answer(_ proposal: HubProposal, accepted: Bool) async {
        storage.hubDecisions[proposal.id] = accepted
        storage.hubProposals.removeAll { $0.id == proposal.id }
        loadHubState()
        await syncHub()
    }

    /// No "[>] " prefix: the planner deletes those when it replans a day, and
    /// this block was approved by hand.
    private func addToCalendar(_ block: HubProposal.Block) -> Bool {
        // Already accepted on the Mac, before this phone heard about it.
        let there = calendarService.getEvents(from: block.start, to: block.end)
        if there.contains(where: { $0.title == block.title && $0.start == block.start }) { return true }
        guard let id = calendarService.createEvent(
            title: block.title, start: block.start, end: block.end, notes: "Created by Alignment"
        ) else { return false }
        if let goalId = block.goalId {
            tagEvent(EventTag(
                eventId: id, titleKey: EventTag.titleKey(for: block.title), goalId: goalId, confidence: 1, source: .user
            ))
        }
        refreshEvents(for: block.start)
        return true
    }
}
