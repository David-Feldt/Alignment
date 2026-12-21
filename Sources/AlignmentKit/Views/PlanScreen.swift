import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Tomorrow (or any future day): the day's calendar, plus on-device planning
/// from goals that writes "[>] " blocks straight back to the calendar.
public struct PlanScreen: View {
    @Environment(AppState.self) private var state
    @State private var events: [CalendarEvent] = []
    @State private var showingAddSheet = false
    @State private var eventToDelete: CalendarEvent?

    public init() {}

    public var body: some View {
        @Bindable var state = state

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    PlanDatePicker(date: $state.planDate)

                    ProposalsCard { reload() }

                    AlignmentCard {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                SectionLabel(dayLabel)
                                Spacer()
                                Text("\(events.filter { !$0.effectiveAllDay }.count) events")
                                    .font(.system(size: 11))
                                    .foregroundStyle(AlignmentTheme.textMuted)
                            }
                            DayTimeline(events: events) { event in
                                eventToDelete = event
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(AlignmentTheme.background)
            .scrollDismissesKeyboard(.immediately)
            // Tapping anywhere outside a text field puts the keyboard away.
            .onTapGesture { dismissKeyboard() }
            .confirmationDialog(
                "Delete \"\(eventToDelete?.title ?? "")\"?",
                isPresented: Binding(
                    get: { eventToDelete != nil },
                    set: { if !$0 { eventToDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: eventToDelete
            ) { event in
                Button("Delete from Calendar", role: .destructive) {
                    state.deleteCalendarEvent(event)
                    reload()
                }
            } message: { _ in
                Text("This removes it from your calendar too.")
            }
            .refreshable { reload() }
            .navigationTitle("Plan")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingAddSheet = true } label: {
                        Image(systemName: "plus")
                    }
                    .tint(AlignmentTheme.accent)
                    .disabled(!state.isCalendarConnected)
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                AddBlockSheet(date: state.planDate) { block in
                    _ = state.createCalendarEntry(
                        on: state.planDate,
                        title: block.title,
                        startTime: block.startTime,
                        endTime: block.endTime,
                        category: block.category,
                        details: block.details
                    )
                    reload()
                }
            }
        }
        .onAppear { reload() }
        .onChange(of: state.planDate) { reload() }
    }

    private var dayLabel: String {
        let date = state.planDate
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    private func reload() {
        events = state.events(forPlanDate: state.planDate, forceRefresh: true)
    }
}

/// Six nearby days and a calendar picker for any future date.
struct PlanDatePicker: View {
    @Binding var date: Date
    @State private var showingCalendar = false

    private var days: [Date] {
        let today = Calendar.current.startOfDay(for: Date())
        return (0..<6).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    private var isOtherDate: Bool {
        !days.contains { Calendar.current.isDate($0, inSameDayAs: date) }
    }

    var body: some View {
        AlignmentCard(padding: 14) {
            HStack(spacing: 6) {
                ForEach(days, id: \.self) { day in
                    let isSelected = Calendar.current.isDate(day, inSameDayAs: date)
                    Button {
                        date = day
                    } label: {
                        VStack(spacing: 3) {
                            Text(day.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.8)
                                .foregroundStyle(isSelected ? .white : AlignmentTheme.textSecondary)
                            Text(day.formatted(.dateTime.day()))
                                .font(.system(size: 16, weight: .semibold, design: .serif))
                                .foregroundStyle(isSelected ? .white : AlignmentTheme.textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(isSelected ? AlignmentTheme.ruleStrong : Color.clear)
                        .overlay(
                            Rectangle()
                                .stroke(isSelected ? Color.clear : AlignmentTheme.border, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showingCalendar = true
                } label: {
                    VStack(spacing: 3) {
                        Text(isOtherDate ? date.formatted(.dateTime.month(.abbreviated)) : "MORE")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.8)
                        Group {
                            if isOtherDate {
                                Text(date.formatted(.dateTime.day()))
                            } else {
                                Image(systemName: "calendar")
                            }
                        }
                        .font(.system(size: 16, weight: .semibold, design: .serif))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundStyle(isOtherDate ? .white : AlignmentTheme.textPrimary)
                    .background(isOtherDate ? AlignmentTheme.ruleStrong : Color.clear)
                    .overlay(
                        Rectangle()
                            .stroke(isOtherDate ? Color.clear : AlignmentTheme.border, lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose a date")
                .accessibilityValue(date.formatted(date: .complete, time: .omitted))
                .popover(isPresented: $showingCalendar) {
                    DatePicker(
                        "Plan date",
                        selection: $date,
                        in: Calendar.current.startOfDay(for: Date())...,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .tint(AlignmentTheme.accent)
                    .padding()
                    .frame(width: 320)
                    .presentationCompactAdaptation(.popover)
                    .onChange(of: date) { _, _ in showingCalendar = false }
                }
            }
        }
    }
}

/// Manual block entry, for the times the plan needs a nudge rather than a rerun.
///
/// Times start on the quarter hour and step in fives: plan blocks sit on a
/// 15-minute grid like the recommender's, and a minute-by-minute wheel makes
/// hitting one a chore.
struct AddBlockSheet: View {
    static let startStep = 15
    static let pickerStep = 5

    /// What the sheet hands back, so adding a field doesn't grow the closure.
    struct Draft {
        var title: String
        var details: String?
        var category: String?
        var startTime: String
        var endTime: String
    }

    let date: Date
    let onAdd: (Draft) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var category = ""
    @State private var start: Date
    @State private var end: Date

    init(date: Date, onAdd: @escaping (Draft) -> Void) {
        self.date = date
        self.onAdd = onAdd
        let start = DateKey.rounded(Date(), toNearest: Self.startStep)
        _start = State(initialValue: start)
        _end = State(initialValue: start.addingTimeInterval(3600))
    }

    var body: some View {
        NavigationStack {
            Form {
                // What it is, then when it is — the same order, and the same
                // grouping, as the goal editor.
                Section {
                    TextField("Title", text: $title)
                    TextField("Description", text: $details, axis: .vertical)
                        .lineLimit(1...3)
                    Picker("Category", selection: $category) {
                        Text("None").tag("")
                        ForEach(GoalCategory.all) { Text($0.label).tag($0.key) }
                    }
                }

                Section {
                    SteppedTimePicker("Start", selection: $start, minuteInterval: Self.pickerStep)
                        .accessibilityIdentifier("add-block-start")
                    SteppedTimePicker("End", selection: $end, minuteInterval: Self.pickerStep)
                        .accessibilityIdentifier("add-block-end")
                }
            }
            .onChange(of: start) { old, new in
                // Drag the end along so the block keeps its length.
                end = end.addingTimeInterval(new.timeIntervalSince(old))
            }
            .navigationTitle("New block")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        onAdd(Draft(
                            title: title,
                            details: details.isEmpty ? nil : details,
                            category: category.isEmpty ? nil : category,
                            startTime: DateKey.clock(from: start),
                            endTime: DateKey.clock(from: end)
                        ))
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || end <= start)
                }
            }
        }
        .presentationDetents([.medium])
    }
}


private func dismissKeyboard() {
    #if canImport(UIKit)
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    #endif
}


/// A time picker that moves in whole minute steps. SwiftUI's `DatePicker` has
/// no minute-interval option, so on iOS this is `UIDatePicker`; elsewhere (the
/// macOS test build) it falls back to the plain picker.
struct SteppedTimePicker: View {
    let label: String
    @Binding var selection: Date
    let minuteInterval: Int

    init(_ label: String, selection: Binding<Date>, minuteInterval: Int) {
        self.label = label
        self._selection = selection
        self.minuteInterval = minuteInterval
    }

    var body: some View {
        #if canImport(UIKit) && os(iOS)
        LabeledContent(label) {
            MinuteIntervalDatePicker(selection: $selection, minuteInterval: minuteInterval)
        }
        #else
        DatePicker(label, selection: $selection, displayedComponents: .hourAndMinute)
        #endif
    }
}

#if canImport(UIKit) && os(iOS)
private struct MinuteIntervalDatePicker: UIViewRepresentable {
    @Binding var selection: Date
    let minuteInterval: Int

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .time
        picker.preferredDatePickerStyle = .compact
        picker.minuteInterval = minuteInterval
        picker.date = selection
        picker.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        picker.setContentHuggingPriority(.required, for: .horizontal)
        picker.setContentCompressionResistancePriority(.required, for: .horizontal)
        return picker
    }

    // Without this SwiftUI gives the compact picker no size, and it renders
    // as nothing — an empty row with nowhere to tap.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView picker: UIDatePicker, context: Context) -> CGSize? {
        picker.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
    }

    func updateUIView(_ picker: UIDatePicker, context: Context) {
        context.coordinator.selection = $selection
        picker.minuteInterval = minuteInterval
        if picker.date != selection { picker.date = selection }
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    final class Coordinator {
        var selection: Binding<Date>

        init(selection: Binding<Date>) { self.selection = selection }

        @objc func changed(_ picker: UIDatePicker) { selection.wrappedValue = picker.date }
    }
}
#endif
