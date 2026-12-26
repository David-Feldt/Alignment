import SwiftUI

/// Goals grouped by category. A goal whose `category` isn't one of these keys renders under "Other".
public struct GoalCategory: Identifiable, Hashable, Sendable {
    public let key: String
    public let label: String
    public let color: Color
    public let systemImage: String

    public var id: String { key }

    /// One hue each, red through violet in list order, so no two categories
    /// read alike. "Other" stays neutral grey.
    public static let all: [GoalCategory] = [
        .init(key: "life", label: "Life", color: Color(hex: 0xE53935), systemImage: "house.fill"),
        .init(key: "social", label: "Social", color: Color(hex: 0xF57C00), systemImage: "person.2.fill"),
        .init(key: "activity", label: "Activity", color: Color(hex: 0xE8A200), systemImage: "figure.strengthtraining.traditional"),
        .init(key: "relax", label: "Relax", color: Color(hex: 0x43A047), systemImage: "figure.mind.and.body"),
        .init(key: "entertainment", label: "Entertainment", color: Color(hex: 0x00ACC1), systemImage: "film.fill"),
        .init(key: "creative", label: "Creative", color: Color(hex: 0x1E88E5), systemImage: "paintpalette.fill"),
        .init(key: "learning", label: "Learning", color: Color(hex: 0x5E35B1), systemImage: "book.fill"),
        .init(key: "productive", label: "Productive", color: Color(hex: 0xAD1FA0), systemImage: "briefcase.fill"),
        .init(key: "other", label: "Other", color: Color(hex: 0x78909C), systemImage: "square.grid.2x2.fill"),
    ]

    package static func named(_ key: String?) -> GoalCategory {
        all.first { $0.key == key } ?? all[all.count - 1]
    }
}

public struct GoalsScreen: View {
    @Environment(AppState.self) private var state
    @State private var editingGoal: Goal?
    @State private var isAddingGoal = false

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if state.goals.isEmpty {
                        emptyState
                    } else {
                        AlignmentCard(padding: 16) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    SectionLabel("Goals")
                                    Spacer()
                                    Text("\(state.goals.count)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(AlignmentTheme.textMuted)
                                }

                                ForEach(Array(state.goals.enumerated()), id: \.element.id) { index, goal in
                                    if index > 0 { Rule() }
                                    HStack(spacing: 4) {
                                        GoalRow(goal: goal)
                                        if state.goals.count > 1 { GoalDragHandle() }
                                    }
                                        .contentShape(Rectangle())
                                        .onTapGesture { editingGoal = goal }
                                        .draggable(goal.id) { GoalRow(goal: goal).padding(.horizontal, 12) }
                                        .goalDropTarget(at: index, in: state.goals, move: state.moveGoal)
                                        .contextMenu {
                                            Button("Edit") { editingGoal = goal }
                                            GoalMoveButtons(goal: goal, index: index, count: state.goals.count, move: state.moveGoal)
                                            Button("Delete", role: .destructive) {
                                                state.deleteGoal(id: goal.id)
                                            }
                                        }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(AlignmentTheme.background)
            .navigationTitle("Goals")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { isAddingGoal = true } label: {
                        Image(systemName: "plus")
                    }
                    .tint(AlignmentTheme.accent)
                    .accessibilityIdentifier("add-goal")
                }
            }
            .sheet(item: $editingGoal) { goal in
                GoalEditor(
                    goal: goal,
                    onSave: { state.saveGoal($0) },
                    onDelete: { state.deleteGoal(id: goal.id) }
                )
            }
            .sheet(isPresented: $isAddingGoal) { AddGoalSheet() }
        }
    }

    private var emptyState: some View {
        AlignmentCard {
            VStack(spacing: 12) {
                Image(systemName: "flag")
                    .font(.system(size: 28))
                    .foregroundStyle(AlignmentTheme.textMuted)
                Text("No goals yet")
                    .font(.alignmentBody)
                    .foregroundStyle(AlignmentTheme.textPrimary)
                Text("Goals feed the daily analysis and the plan.")
                    .font(.alignmentCaption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(AlignmentTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
    }
}

/// One goal in the flat list. The category no longer groups the list, so the
/// row carries its colour and icon itself.
package struct GoalRow: View {
    let goal: Goal

    package init(goal: Goal) { self.goal = goal }

    private var category: GoalCategory { GoalCategory.named(goal.category) }

    private var subtitle: String {
        [goal.scheduleLabel, goal.preferredTimesLabel]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    package var body: some View {
        HStack(spacing: 12) {
            Image(systemName: category.systemImage)
                .font(.system(size: 12))
                .foregroundStyle(category.color)
                .frame(width: 26, height: 26)
                .overlay(Circle().stroke(category.color.opacity(0.35), lineWidth: 0.75))

            VStack(alignment: .leading, spacing: 2) {
                Text(goal.title)
                    .font(.alignmentTitle)
                    .foregroundStyle(AlignmentTheme.textPrimary)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.alignmentByline)
                        .foregroundStyle(AlignmentTheme.textSecondary)
                }
            }

            Spacer(minLength: 0)

        }
        .padding(.vertical, 10)
    }

    static func format(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if let whole = Int(exactly: value) { return String(whole) }
        return value == value.rounded() ? String(value) : String(format: "%.1f", value)
    }
}

/// Create / edit sheet covering the fields the planner and review read.
struct GoalEditor: View {
    @State private var goal: Goal
    /// Numeric fields are edited as text so "cleared" stays expressible.
    @State private var sessionLengthText: String
    private let isNew: Bool
    private let onSave: (Goal) -> Void
    /// Nil for a new goal, which has nothing to delete yet.
    private let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false

    init(
        goal: Goal,
        isNew: Bool = false,
        onSave: @escaping (Goal) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        _goal = State(initialValue: goal)
        _sessionLengthText = State(initialValue: GoalNumberField.text(from: goal.timeCommitmentMinutes))
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = isNew ? nil : onDelete
    }

    /// Folds the text-backed fields back into the goal on save.
    private var edited: Goal {
        var result = goal
        result.timeCommitmentMinutes = GoalNumberField.int(from: sessionLengthText)
        return result
    }

    /// The goal read back as a sentence, under the fields that build it.
    private var sentence: String {
        let title = goal.title.isEmpty ? "This goal" : goal.title
        let schedule = edited.scheduleLabel.replacingOccurrences(of: " · ", with: ", ")
        guard !schedule.isEmpty else { return "\(title) — add how often." }
        let when = goal.preferredTimes.isEmpty
            ? ""
            : ", in the " + goal.preferredTimes.map { $0.label.lowercased() }.joined(separator: " or ")
        return "\(title): \(schedule.lowercasedFirst)\(when)."
    }

    private var frequencyBinding: Binding<GoalFrequency> {
        Binding(
            get: { GoalFrequency(timesPerPeriod: goal.timesPerPeriod, period: goal.period) },
            set: { frequency in
                (goal.timesPerPeriod, goal.period) = frequency.schedule(keeping: goal.timesPerPeriod)
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $goal.title)
                    TextField("Description", text: Binding(
                        get: { goal.description ?? "" },
                        set: { goal.description = $0.isEmpty ? nil : $0 }
                    ), axis: .vertical)
                    .lineLimit(1...3)

                    Picker("Category", selection: Binding(
                        get: { goal.category ?? "other" },
                        set: { goal.category = $0 }
                    )) {
                        ForEach(GoalCategory.all) { Text($0.label).tag($0.key) }
                    }
                }

                Section {
                    Picker("How often", selection: frequencyBinding) {
                        ForEach(GoalFrequency.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("goal-frequency")
                    if frequencyBinding.wrappedValue == .multiple {
                        Stepper(value: $goal.timesPerPeriod, in: GoalFrequency.multipleRange) {
                            Text("\(goal.timesPerPeriod) times a week")
                        }
                    }
                    HStack {
                        Text("Length")
                        Spacer()
                        TextField("Any", text: $sessionLengthText)
                            .keyboardTypeNumber()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 52)
                            .accessibilityIdentifier("goal-session-length")
                        Text("min each")
                            .foregroundStyle(AlignmentTheme.textMuted)
                    }

                    Picker("Days", selection: $goal.days) {
                        ForEach(GoalDays.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text(sentence)
                        .accessibilityIdentifier("goal-sentence")
                }

                Section("Preferred times") {
                    ForEach(GoalTimeOfDay.allCases, id: \.self) { time in
                        Toggle(time.label, isOn: Binding(
                            get: { goal.preferredTimes.contains(time) },
                            set: { isOn in
                                if isOn {
                                    if !goal.preferredTimes.contains(time) { goal.preferredTimes.append(time) }
                                } else {
                                    goal.preferredTimes.removeAll { $0 == time }
                                }
                            }
                        ))
                        .tint(AlignmentTheme.accent)
                    }
                }

                if let onDelete {
                    Section {
                        Button("Delete goal", role: .destructive) { confirmingDelete = true }
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("delete-goal")
                    }
                    .confirmationDialog(
                        "Delete \"\(goal.title)\"?",
                        isPresented: $confirmingDelete,
                        titleVisibility: .visible
                    ) {
                        Button("Delete goal", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    } message: {
                        Text("This can't be undone.")
                    }
                }
            }
            .navigationTitle(isNew ? "New goal" : "Edit goal")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(edited)
                        dismiss()
                    }
                    .disabled(goal.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

private extension View {
    /// `.keyboardType` is iOS-only; the package also builds for macOS tests.
    func keyboardTypeNumber() -> some View {
        #if os(iOS)
        return keyboardType(.numberPad)
        #else
        return self
        #endif
    }
}
