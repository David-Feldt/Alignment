import SwiftUI

/// Starting points for a new goal — planned goals across every category, each
/// already filled in so one tap adds it. Offered on first run and from the
/// Goals tab's add button.
enum GoalSuggestions {
    static let all: [Goal] = [
        Goal(title: "Cook a proper meal", goalType: .habit, timesPerPeriod: 3, period: .week,
             timeCommitmentMinutes: 45, preferredTimes: [.evening], category: "life"),
        Goal(title: "Chores and tidying", goalType: .timeManagement, timesPerPeriod: 1, period: .week,
             days: .weekends, timeCommitmentMinutes: 60, category: "life"),

        Goal(title: "Time with friends", goalType: .habit, timesPerPeriod: 1, period: .week,
             timeCommitmentMinutes: 120, preferredTimes: [.evening], category: "social"),
        Goal(title: "Call family", goalType: .habit, timesPerPeriod: 1, period: .week,
             timeCommitmentMinutes: 30, preferredTimes: [.evening], category: "social"),

        Goal(title: "Exercise", goalType: .habit, timesPerPeriod: 3, period: .week,
             timeCommitmentMinutes: 30, preferredTimes: [.morning], category: "activity"),
        Goal(title: "Go for a walk", goalType: .wellness,
             timeCommitmentMinutes: 30, preferredTimes: [.afternoon], category: "activity"),

        Goal(title: "Meditate", goalType: .wellness,
             timeCommitmentMinutes: 10, preferredTimes: [.morning], category: "relax"),
        Goal(title: "Wind down without screens", goalType: .wellness,
             timeCommitmentMinutes: 30, preferredTimes: [.night], category: "relax"),

        Goal(title: "Watch a film", goalType: .habit, timesPerPeriod: 1, period: .week,
             days: .weekends, timeCommitmentMinutes: 120, preferredTimes: [.evening], category: "entertainment"),
        Goal(title: "Play games", goalType: .habit, timesPerPeriod: 2, period: .week,
             timeCommitmentMinutes: 60, preferredTimes: [.evening], category: "entertainment"),

        Goal(title: "Creative project", goalType: .habit, timesPerPeriod: 2, period: .week,
             timeCommitmentMinutes: 60, category: "creative"),
        Goal(title: "Practise an instrument", goalType: .habit, timesPerPeriod: 3, period: .week,
             timeCommitmentMinutes: 30, preferredTimes: [.evening], category: "creative"),

        Goal(title: "Read", goalType: .habit,
             timeCommitmentMinutes: 20, preferredTimes: [.evening], category: "learning"),
        Goal(title: "Learn a language", goalType: .habit,
             timeCommitmentMinutes: 15, preferredTimes: [.morning], category: "learning"),

        Goal(title: "Deep work", goalType: .timeManagement, days: .weekdays,
             timeCommitmentMinutes: 90, preferredTimes: [.morning], category: "productive"),
        Goal(title: "Plan the week", goalType: .timeManagement, timesPerPeriod: 1, period: .week,
             days: .weekends, timeCommitmentMinutes: 30, category: "productive"),
    ]

    /// Suggestions whose title isn't already a goal, so adding one takes it
    /// off the list and deleting the goal brings it back.
    static func remaining(given goals: [Goal]) -> [Goal] {
        let added = Set(goals.map { $0.title.lowercased() })
        return all.filter { !added.contains($0.title.lowercased()) }
    }

    /// A fresh copy to save, so a suggestion added, deleted and added again
    /// never reuses an id.
    static func instance(of suggestion: Goal) -> Goal {
        var goal = suggestion
        goal.id = UUID().uuidString
        goal.createdAt = Date()
        return goal
    }
}

/// "Write your own" first, then ideas the on-device model wrote for this
/// user, then the fixed suggestions not yet added, grouped by category.
struct GoalSuggestionsCard: View {
    @Environment(AppState.self) private var state
    let goals: [Goal]
    let onAdd: (Goal) -> Void
    let onWriteOwn: () -> Void
    @State private var hasAsked = false

    /// The model's ideas not yet added, matched on title like the fixed ones.
    private var personal: [Goal] {
        let added = Set(goals.map { $0.title.lowercased() })
        return state.personalSuggestions.filter { !added.contains($0.title.lowercased()) }
    }

    private var groups: [(category: GoalCategory, goals: [Goal])] {
        let remaining = GoalSuggestions.remaining(given: goals)
        return GoalCategory.all.compactMap { category in
            let inCategory = remaining.filter { $0.category == category.key }
            return inCategory.isEmpty ? nil : (category, inCategory)
        }
    }

    var body: some View {
        AlignmentCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: onWriteOwn) {
                    Label("Write your own", systemImage: "square.and.pencil")
                        .font(.alignmentBody)
                        .padding(.vertical, 10)
                }
                .tint(AlignmentTheme.accent)
                .accessibilityIdentifier("write-own-goal")
                Rule()

                if !personal.isEmpty || state.isSuggestingGoals {
                    HStack {
                        SectionLabel("For you")
                        Spacer()
                        if state.isSuggestingGoals { ProgressView().controlSize(.small) }
                    }
                    .padding(.top, 6)
                    ForEach(personal, id: \.title) { row($0) }
                    Rule()
                }

                SectionLabel("Suggestions")
                    .padding(.top, 6)
                ForEach(Array(groups.enumerated()), id: \.element.category.key) { index, group in
                    if index > 0 { Rule() }
                    Text(group.category.label)
                        .font(.alignmentByline)
                        .foregroundStyle(AlignmentTheme.textMuted)
                        .padding(.top, 6)
                    ForEach(group.goals, id: \.title) { row($0) }
                }
            }
        }
        // Asked on arrival, and again once the goals have settled after an
        // add or delete, since what's missing has changed.
        .task(id: goals.count) {
            if hasAsked { try? await Task.sleep(for: .seconds(1.5)) }
            guard !Task.isCancelled else { return }
            hasAsked = true
            await state.refreshPersonalSuggestions()
        }
    }

    private func row(_ suggestion: Goal) -> some View {
        Button { onAdd(suggestion) } label: {
            HStack {
                GoalRow(goal: suggestion)
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AlignmentTheme.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("suggestion-\(suggestion.title)")
    }
}

/// The Goals tab's add button: the same suggestions as first run, plus your
/// own. Goals added here are listed at the top and can be edited from there.
struct AddGoalSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var addedIds: [String] = []
    @State private var editingGoal: Goal?
    @State private var isWritingOwn = false

    private var added: [Goal] {
        addedIds.compactMap { id in state.goals.first { $0.id == id } }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Tap a suggestion to add it, then edit it if it isn't quite right.")
                        .font(.alignmentCaption)
                        .foregroundStyle(AlignmentTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !added.isEmpty {
                        AlignmentCard(padding: 16) {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionLabel("Added")
                                ForEach(Array(added.enumerated()), id: \.element.id) { index, goal in
                                    if index > 0 { Rule() }
                                    Button { editingGoal = goal } label: {
                                        HStack {
                                            GoalRow(goal: goal)
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(AlignmentTheme.good)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    GoalSuggestionsCard(
                        goals: state.goals,
                        onAdd: add,
                        onWriteOwn: { isWritingOwn = true }
                    )
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(AlignmentTheme.background)
            .navigationTitle("Add a goal")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .tint(AlignmentTheme.accent)
                }
            }
            .sheet(item: $editingGoal) { goal in
                GoalEditor(
                    goal: goal,
                    onSave: { state.saveGoal($0) },
                    onDelete: { state.deleteGoal(id: goal.id) }
                )
            }
            .sheet(isPresented: $isWritingOwn) {
                GoalEditor(
                    goal: Goal(title: "", goalType: .habit, category: "other"),
                    isNew: true,
                    onSave: { goal in
                        state.saveGoal(goal)
                        addedIds.append(goal.id)
                    }
                )
            }
        }
    }

    private func add(_ suggestion: Goal) {
        let goal = GoalSuggestions.instance(of: suggestion)
        withAnimation {
            state.saveGoal(goal)
            addedIds.append(goal.id)
        }
    }
}
