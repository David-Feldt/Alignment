import SwiftUI

/// Pairing and status for Alignment Hub on the Mac.
struct HubCard: View {
    @Environment(AppState.self) private var state
    @State private var key = ""
    @State private var host = ""

    var body: some View {
        AlignmentCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("Mac")
                TextField("Mac address (optional)", text: $host)
                    .autocorrectionDisabled()
                    .font(.alignmentBody)
                Text("For Tailscale, enter your Mac’s Tailscale IPv4 address or DNS name. Leave blank to find it on Wi-Fi.")
                    .font(.alignmentCaption)
                    .foregroundStyle(AlignmentTheme.textSecondary)
                Button("Save address") { Task { await state.saveHubHost(host) } }
                    .disabled(state.isSyncingHub)
                if state.isHubPaired {
                    ConnectionRow(
                        icon: "laptopcomputer",
                        title: "Alignment Hub",
                        subtitle: state.lastHubSync.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet",
                        isConnected: state.lastHubSync != nil,
                        actionTitle: state.isSyncingHub ? "Syncing…" : "Sync now",
                        action: { Task { await state.syncHub(showingErrors: true) } }
                    )
                    .disabled(state.isSyncingHub)
                    Button("Unpair") { state.unpairHub() }
                        .font(.system(size: 13, weight: .semibold))
                        .tint(AlignmentTheme.accent)
                } else {
                    Text("Send goals, calendar and Health data to Alignment Hub on your Mac. Choose Copy pairing key there, then paste it here.")
                        .font(.alignmentCaption)
                        .foregroundStyle(AlignmentTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        SecureField("Pairing key", text: $key)
                            .font(.alignmentBody)
                            .autocorrectionDisabled()
                        Button("Pair") {
                            Task {
                                await state.saveHubHost(host)
                                guard state.hubError == nil else { return }
                                await state.pairHub(with: key)
                                if state.isHubPaired { key = "" }
                            }
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .tint(AlignmentTheme.accent)
                        .disabled(key.isEmpty)
                    }
                }
                if let error = state.hubError {
                    Text(error)
                        .font(.alignmentCaption)
                        .foregroundStyle(AlignmentTheme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { host = state.hubHost }
        .onChange(of: state.hubHost) { _, value in host = value }
    }
}

/// What an assistant suggested through the Mac, waiting for a yes or no.
struct ProposalsCard: View {
    @Environment(AppState.self) private var state
    @State private var answering: String?
    var onAnswer: () -> Void = {}

    var body: some View {
        if !state.hubProposals.isEmpty {
            AlignmentCard {
                VStack(alignment: .leading, spacing: 16) {
                    SectionLabel("Suggested by your assistant")
                    ForEach(state.hubProposals) { proposal in
                        row(proposal)
                    }
                }
            }
        }
    }

    private func row(_ proposal: HubProposal) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(proposal.title(for: current(proposal))).font(.alignmentBody).foregroundStyle(AlignmentTheme.textPrimary)
            Text(proposal.detail(for: current(proposal))).font(.alignmentCaption).foregroundStyle(AlignmentTheme.textSecondary)
            if let reason = proposal.reason {
                Text(reason).font(.alignmentCaption).foregroundStyle(AlignmentTheme.textMuted)
            }
            HStack(spacing: 20) {
                Button(proposal.block == nil ? "Accept" : "Add to calendar") { answer(proposal, state.accept) }
                Button("Decline") { answer(proposal, state.decline) }
                    .tint(AlignmentTheme.textSecondary)
            }
            .font(.system(size: 13, weight: .semibold))
            .tint(AlignmentTheme.accent)
            .padding(.top, 4)
            // A second tap while the first is syncing would add it twice.
            .disabled(answering != nil)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func answer(_ proposal: HubProposal, _ action: @escaping (HubProposal) async -> Void) {
        answering = proposal.id
        Task {
            await action(proposal)
            answering = nil
            onAnswer()
        }
    }

    private func current(_ proposal: HubProposal) -> Goal? {
        state.goals.first { $0.id == proposal.goal?.goalId }
    }
}

package extension HubProposal {
    /// `current` is the goal being changed, if it is a change.
    func title(for current: Goal?) -> String {
        if let block { return block.title }
        if let current { return "Change goal: \(current.title)" }
        return "New goal: \(goal?.title ?? "")"
    }

    /// Everything that would change, so nothing is accepted unseen.
    func detail(for current: Goal?) -> String {
        if let block {
            let day = block.start.formatted(.dateTime.weekday(.wide).month().day())
            return "\(day), \((block.start..<block.end).formatted(date: .omitted, time: .shortened))"
        }
        guard let change = goal else { return "" }
        let goal = change.applied(to: current ?? Goal(title: change.title ?? "", goalType: .habit))
        return [
            change.goalId != nil ? change.title.map { "Rename to \($0)" } : nil,
            goal.scheduleLabel,
            change.preferredTimes.map { _ in goal.preferredTimesLabel },
            change.category.map { GoalCategory.named($0).label },
            change.description,
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
