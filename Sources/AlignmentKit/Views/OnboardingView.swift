import SwiftUI

/// First run: what the app is, then goals, then the data sources that measure
/// them. Goals are the point — everything else reads against them — so that
/// step does most of the work, and every step can be skipped.
struct OnboardingView: View {
    @Environment(AppState.self) private var state
    @State private var step: Step = .welcome
    @State private var editingGoal: Goal?
    @State private var isAddingGoal = false

    enum Step: Int, CaseIterable {
        case welcome, goals, connect
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: return "Get started"
        case .goals: return state.goals.isEmpty ? "Skip for now" : "Continue"
        case .connect: return "Finish"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case .welcome: welcome
                    case .goals: goals
                    case .connect: connect
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(AlignmentTheme.background)
            .safeAreaInset(edge: .bottom) { footer }
            .navigationTitle(step == .welcome ? "" : "Step \(step.rawValue) of \(Step.allCases.count - 1)")
            .inlineNavigationTitle()
            .toolbar {
                if let previous = Step(rawValue: step.rawValue - 1) {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Back") { withAnimation { step = previous } }
                            .tint(AlignmentTheme.accent)
                    }
                }
            }
            .sheet(item: $editingGoal) { goal in
                GoalEditor(
                    goal: goal,
                    onSave: { state.saveGoal($0) },
                    onDelete: { state.deleteGoal(id: goal.id) }
                )
            }
            .sheet(isPresented: $isAddingGoal) {
                GoalEditor(
                    goal: Goal(title: "", goalType: .habit, category: "other"),
                    isNew: true,
                    onSave: { state.saveGoal($0) }
                )
            }
        }
    }

    // MARK: - Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 20) {
            Masthead("Alignment", subtitle: "Your days, against your goals")
                .padding(.top, 24)

            Text("Say what you want to make time for. Alignment reads your calendar, sleep and screen time, and shows how each day lines up.")
                .font(.alignmentBody)
                .foregroundStyle(AlignmentTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            AlignmentCard {
                VStack(alignment: .leading, spacing: 14) {
                    feature("flag.fill", "Goals", "What matters, and how often.")
                    feature("calendar", "Plan", "Time for each goal, booked around your calendar.")
                    feature("square.text.square", "Review", "Each day measured against your goals.")
                }
            }

            privacyNote
        }
    }

    private var goals: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(
                "What do you want to make time for?",
                "Pick a few to start. You can change any of them later in Goals."
            )

            if !state.goals.isEmpty {
                AlignmentCard(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel("Your goals")
                        ForEach(Array(state.goals.enumerated()), id: \.element.id) { index, goal in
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
                onWriteOwn: { isAddingGoal = true }
            )
        }
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(
                "Let it count for you",
                "Connected sources track your goals without you logging anything. Each is optional and can be changed later in Settings."
            )
            ConnectionStatusCard()
            privacyNote
        }
    }

    // MARK: - Pieces

    private var footer: some View {
        VStack(spacing: 0) {
            Rule()
            Button(action: advance) {
                Text(primaryTitle).frame(maxWidth: .infinity)
            }
            .buttonStyle(EditorialButtonStyle())
            .accessibilityIdentifier("onboarding-continue")
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(AlignmentTheme.background)
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(AlignmentTheme.accent)
            Text("All your data stays on your device.")
                .font(.alignmentCaption)
                .foregroundStyle(AlignmentTheme.textSecondary)
        }
    }

    private func header(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.alignmentDisplay)
                .foregroundStyle(AlignmentTheme.textPrimary)
            Text(subtitle)
                .font(.alignmentCaption)
                .foregroundStyle(AlignmentTheme.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(AlignmentTheme.textSecondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.alignmentTitle)
                    .foregroundStyle(AlignmentTheme.textPrimary)
                Text(detail)
                    .font(.alignmentCaption)
                    .foregroundStyle(AlignmentTheme.textSecondary)
            }
        }
    }

    // MARK: - Actions

    private func add(_ suggestion: Goal) {
        withAnimation { state.saveGoal(GoalSuggestions.instance(of: suggestion)) }
    }

    private func advance() {
        if let next = Step(rawValue: step.rawValue + 1) {
            withAnimation { step = next }
        } else {
            state.completeOnboarding()
        }
    }
}
