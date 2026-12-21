import AlignmentKit
import HubKit
import SwiftUI

struct GoalsPage: View {
    @Environment(HubModel.self) private var model
    @State private var editing: Goal?

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Suggestions()
                    list
                }
                .padding(.vertical, 18)
            }
            .scrollIndicators(.never)
            ScrollView {
                if let editing {
                    GoalForm(goal: editing, isNew: !model.goals.contains { $0.id == editing.id }) { self.editing = nil }
                        .id(editing.id)
                        .padding(.vertical, 18)
                } else {
                    EmptyNote("Choose a goal to edit it.").padding(.top, 40).frame(maxWidth: .infinity)
                }
            }
            .scrollIndicators(.never)
            .frame(width: 320)
        }
        .frame(maxWidth: 1200)
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity)
        .onAppear { editing = model.goals.first }
    }

    private var list: some View {
        AlignmentCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel("Goals, last 7 days")
                    Spacer()
                    Button("New goal") { editing = Goal(title: "", goalType: .habit) }
                }
                if model.goals.isEmpty {
                    EmptyNote(model.lastSync == nil
                        ? "Pair your iPhone in Settings to bring your goals here, or add one now."
                        : "No goals yet. One you add here goes to your iPhone too.")
                        .padding(.vertical, 16)
                }
                ForEach(Array(model.goals.enumerated()), id: \.element.id) { index, goal in
                    if index > 0 { Rule() }
                    Button { editing = goal } label: {
                        HStack(spacing: 16) {
                            GoalRow(goal: goal)
                            Progress(goal: goal, progress: model.progress[goal.id])
                        }
                        .padding(.horizontal, 8)
                        .background(editing?.id == goal.id ? AlignmentTheme.surfaceLight : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// One mark per session the goal asks for, filled as they're done.
private struct Progress: View {
    let goal: Goal
    let progress: Report.GoalProgress?

    var body: some View {
        let done = progress?.sessions ?? 0, target = goal.timesPerWeek
        let color = GoalCategory.named(goal.category).color
        VStack(alignment: .trailing, spacing: 5) {
            Text("\(done) of \(target)").font(.alignmentTitle).foregroundStyle(AlignmentTheme.textPrimary)
            if target <= 14 {
                HStack(spacing: 3) {
                    ForEach(0..<target, id: \.self) { index in
                        Rectangle().fill(index < done ? color : AlignmentTheme.border).frame(width: 9, height: 4)
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(done) of \(target) in the last 7 days")
    }
}

private struct GoalForm: View {
    @Environment(HubModel.self) private var model
    @State private var goal: Goal
    @State private var minutes: String
    @State private var isDeleting = false
    let isNew: Bool
    let close: () -> Void

    init(goal: Goal, isNew: Bool, close: @escaping () -> Void) {
        _goal = State(initialValue: goal)
        _minutes = State(initialValue: GoalNumberField.text(from: goal.timeCommitmentMinutes))
        self.isNew = isNew
        self.close = close
    }

    private var hasTitle: Bool { !goal.title.trimmingCharacters(in: .whitespaces).isEmpty }

    private var frequency: Binding<GoalFrequency> {
        Binding(
            get: { GoalFrequency(timesPerPeriod: goal.timesPerPeriod, period: goal.period) },
            set: { (goal.timesPerPeriod, goal.period) = $0.schedule(keeping: goal.timesPerPeriod) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionLabel(isNew ? "New goal" : "Edit goal")
            LineField(prompt: "Title", text: $goal.title)
            LineField(prompt: "Description", text: Binding(
                get: { goal.description ?? "" }, set: { goal.description = $0.isEmpty ? nil : $0 }
            ), lines: 1...3)
            Field(label: "Category") { categories }
            Field(label: "How often") {
                Picker("How often", selection: frequency) {
                    ForEach(GoalFrequency.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                if frequency.wrappedValue == .multiple {
                    Stepper("\(goal.timesPerPeriod) times a week", value: $goal.timesPerPeriod, in: GoalFrequency.multipleRange)
                        .font(.alignmentCaption)
                        .foregroundStyle(AlignmentTheme.textSecondary)
                }
            }
            HStack(alignment: .top, spacing: 24) {
                Field(label: "Minutes each time") { LineField(prompt: "Any", text: $minutes) }.frame(width: 110)
                Field(label: "Days") {
                    Picker("Days", selection: $goal.days) {
                        ForEach(GoalDays.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                }
            }
            Field(label: "Preferred times") {
                HStack(spacing: 6) {
                    ForEach(GoalTimeOfDay.allCases, id: \.self) { time in
                        let isOn = goal.preferredTimes.contains(time)
                        chip(time.label, isOn: isOn) {
                            if isOn { goal.preferredTimes.removeAll { $0 == time } } else { goal.preferredTimes.append(time) }
                        }
                    }
                }
            }
            HStack(spacing: 18) {
                Button("Save") {
                    goal.timeCommitmentMinutes = GoalNumberField.int(from: minutes)
                    model.saveGoal(goal)
                    close()
                }
                .buttonStyle(EditorialButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!hasTitle)
                .opacity(hasTitle ? 1 : 0.35)
                Button("Cancel", action: close)
                    .buttonStyle(LinkStyle(color: AlignmentTheme.textSecondary))
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !isNew { Button("Delete") { isDeleting = true }.buttonStyle(LinkStyle(color: AlignmentTheme.bad)) }
            }
        }
        .confirmationDialog("Delete \"\(goal.title)\"?", isPresented: $isDeleting) {
            Button("Delete goal", role: .destructive) {
                model.deleteGoal(goal.id)
                close()
            }
        } message: {
            Text("It's removed from your iPhone too. This can't be undone.")
        }
    }

    private var categories: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(GoalCategory.all) { category in
                let isOn = GoalCategory.named(goal.category) == category
                Button { goal.category = category.key } label: {
                    HStack(spacing: 5) {
                        Image(systemName: category.systemImage).font(.system(size: 9)).foregroundStyle(isOn ? .white : category.color)
                        Text(category.label).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(isOn ? .white : AlignmentTheme.textPrimary)
                    }
                    .padding(.horizontal, 7).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isOn ? category.color : .clear)
                    .overlay(Rectangle().stroke(isOn ? .clear : AlignmentTheme.border, lineWidth: 0.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private func chip(_ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(isOn ? .white : AlignmentTheme.textPrimary)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(isOn ? AlignmentTheme.ruleStrong : .clear)
                .overlay(Rectangle().stroke(isOn ? .clear : AlignmentTheme.border, lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
