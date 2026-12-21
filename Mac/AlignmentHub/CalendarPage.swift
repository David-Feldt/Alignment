import AlignmentKit
import HubKit
import SwiftUI

/// The week on a grid, full width. A panel opens beside it only when there's
/// something to show: the selected event, a new block, or a suggestion.
struct CalendarPage: View {
    @Environment(HubModel.self) private var model
    @State private var selection: Selection?

    enum Selection: Equatable {
        case event(HubEvent)
        /// A new block starting here.
        case new(Date)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(spacing: 8) {
                HStack {
                    PageStepper(
                        label: weekLabel, isAway: !isThisWeek,
                        canGoForward: model.week.end < Date().addingTimeInterval(Double(MacCalendar.daysEachWay - 7) * 86400),
                        move: model.moveWeek
                    )
                    if !isThisWeek { Button("This week") { model.showWeek(of: Date()) } }
                    Spacer()
                    Button("New block") { selection = .new(DateKey.rounded(Date().addingTimeInterval(1800), toNearest: 30)) }
                        .disabled(!model.canEditCalendar)
                }
                WeekGrid(selection: $selection)
            }
            if hasRail {
                ScrollView { rail }.frame(width: 270).scrollIndicators(.never)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: hasRail)
        .padding(.horizontal, 36)
        .padding(.top, 10)
        .onChange(of: model.week) { selection = nil }
        .onChange(of: model.weekEvents) { _, events in
            // Keep the panel on the event through a move or a new goal.
            guard case .event(let old) = selection, !events.contains(old) else { return }
            let same = events.filter { $0.id == old.id }
            selection = (same.first { $0.start == old.start } ?? (same.count == 1 ? same.first : nil)).map(Selection.event)
        }
    }

    private var hasRail: Bool { selection != nil || !model.canEditCalendar || !model.proposals.isEmpty }

    @ViewBuilder private var rail: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch selection {
            case .event(let event): EventPanel(event: event) { selection = nil }.id(event)
            case .new(let start): BlockPanel(start: start) { selection = nil }.id(start)
            case nil:
                if !model.canEditCalendar {
                    Notice(
                        title: "Connect your calendar",
                        text: model.lastSync == nil
                            ? "See your week here, and add, move or delete events."
                            : "These events came from your iPhone. Connect this Mac's calendar to add, move or delete them.",
                        action: "Connect"
                    ) { Task { await model.connectCalendar() } }
                }
                Suggestions()
            }
        }
        .padding(.vertical, 8)
    }

    private var isThisWeek: Bool { model.week.contains(Date()) }

    private var weekLabel: String {
        let last = model.week.end.addingTimeInterval(-1)
        return "\(model.week.start.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

// MARK: - Grid

private struct WeekGrid: View {
    @Environment(HubModel.self) private var model
    @Binding var selection: CalendarPage.Selection?

    private static let hourHeight: CGFloat = 46
    private static let gutter: CGFloat = 46

    private var days: [Date] { Report.days(from: model.week.start, through: model.week.end.addingTimeInterval(-1)) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rule(color: AlignmentTheme.ruleStrong, height: 1)
            ScrollViewReader { scroll in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(hour == 0 ? "" : hourLabel(hour))
                                    .font(.system(size: 10))
                                    .foregroundStyle(AlignmentTheme.textMuted)
                                    .offset(y: -6)
                                    .frame(width: Self.gutter, height: Self.hourHeight, alignment: .topLeading)
                                    .id(hour)
                            }
                        }
                        ForEach(days, id: \.self) { day in column(day) }
                    }
                    .padding(.top, 6)
                }
                .onAppear { scroll.scrollTo(7, anchor: UnitPoint(x: 0, y: 0.02)) }
            }
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        (Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: model.week.start) ?? Date()).formatted(.dateTime.hour())
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: Self.gutter, height: 1)
            ForEach(Array(days.enumerated()), id: \.element) { index, day in
                let color = Rainbow.color(index)
                let isToday = Calendar.current.isDateInToday(day), isPast = day < Calendar.current.startOfDay(for: Date())
                VStack(spacing: 4) {
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                            .font(.system(size: 10, weight: .semibold)).tracking(0.8)
                            .foregroundStyle(isToday ? .white : color)
                        Text(day.formatted(.dateTime.day()))
                            .font(.system(size: 18, weight: .semibold, design: .serif))
                            .foregroundStyle(isToday ? .white : isPast ? AlignmentTheme.textMuted : AlignmentTheme.textPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(isToday ? color : .clear)
                    .accessibilityElement(children: .combine)
                    ForEach(events(on: day).filter(\.isAllDay), id: \.key) { event in
                        Button { selection = .event(event) } label: {
                            Text(event.displayTitle)
                                .font(.system(size: 10)).lineLimit(1)
                                .foregroundStyle(AlignmentTheme.textSecondary)
                                .padding(.horizontal, 4).padding(.vertical, 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AlignmentTheme.surfaceLight)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.bottom, 6)
    }

    private func events(on day: Date) -> [HubEvent] {
        let interval = DateKey.dayInterval(for: day)
        return model.weekEvents.filter { $0.start < interval.end && $0.end > interval.start }
    }

    /// Placed by clock time, so hours line up across a daylight saving change.
    private func offset(_ date: Date, in day: Date) -> CGFloat {
        if date <= day { return 0 }
        guard Calendar.current.isDate(date, inSameDayAs: day) else { return Self.hourHeight * 24 }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (CGFloat(parts.hour ?? 0) + CGFloat(parts.minute ?? 0) / 60) * Self.hourHeight
    }

    private func column(_ day: Date) -> some View {
        let placed = Self.lanes(events(on: day).filter { !$0.isAllDay })
        return GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    for hour in 0..<24 {
                        context.fill(Path(CGRect(x: 0, y: CGFloat(hour) * Self.hourHeight, width: size.width, height: 0.5)), with: .color(AlignmentTheme.border))
                    }
                    context.fill(Path(CGRect(x: 0, y: 0, width: 0.5, height: size.height)), with: .color(AlignmentTheme.border))
                }
                .contentShape(Rectangle())
                .onTapGesture { point in
                    let halfHours = Int(point.y / (Self.hourHeight / 2))
                    guard model.canEditCalendar, selection == nil,
                          let start = Calendar.current.date(bySettingHour: min(23, halfHours / 2), minute: halfHours % 2 * 30, second: 0, of: day)
                    else { return selection = nil }
                    selection = .new(start)
                }
                .accessibilityHidden(true)

                if case .new(let start) = selection, Calendar.current.isDate(start, inSameDayAs: day) {
                    Rectangle().fill(AlignmentTheme.accent.opacity(0.12))
                        .overlay(Rectangle().stroke(AlignmentTheme.accent, style: StrokeStyle(lineWidth: 1, dash: [3])))
                        .frame(width: proxy.size.width - 4, height: Self.hourHeight / 2)
                        .offset(x: 2, y: offset(start, in: day))
                        .allowsHitTesting(false)
                }

                ForEach(placed, id: \.event.key) { item in
                    let width = (proxy.size.width - 4) / CGFloat(item.of)
                    let top = offset(item.event.start, in: day)
                    EventBlock(
                        event: item.event, color: color(item.event), isSelected: selection == .event(item.event)
                    )
                    .frame(width: max(8, width - 1), height: max(16, offset(item.event.end, in: day) - top - 1))
                    .offset(x: 2 + width * CGFloat(item.lane), y: top)
                    .onTapGesture { selection = .event(item.event) }
                }

                if Calendar.current.isDateInToday(day) {
                    TimelineView(.everyMinute) { context in
                        Rectangle().fill(AlignmentTheme.bad).frame(height: 1).offset(y: offset(context.date, in: day))
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(height: Self.hourHeight * 24)
    }

    private func color(_ event: HubEvent) -> Color {
        guard let goal = model.goals.first(where: { $0.id == event.goalId }) else { return AlignmentTheme.textMuted }
        return GoalCategory.named(goal.category).color
    }

    /// Events that overlap share the width, side by side.
    static func lanes(_ events: [HubEvent]) -> [(event: HubEvent, lane: Int, of: Int)] {
        var result: [(event: HubEvent, lane: Int, of: Int)] = []
        var cluster: [(event: HubEvent, lane: Int)] = [], ends: [Date] = []
        func close() {
            result += cluster.map { ($0.event, $0.lane, ends.count) }
            cluster = []
            ends = []
        }
        for event in events.sorted(by: { $0.start == $1.start ? $0.end > $1.end : $0.start < $1.start }) {
            if let latest = ends.max(), event.start >= latest { close() }
            // A very short event still needs room for its title.
            let end = max(event.end, event.start.addingTimeInterval(20 * 60))
            if let lane = ends.firstIndex(where: { $0 <= event.start }) {
                ends[lane] = end
                cluster.append((event, lane))
            } else {
                ends.append(end)
                cluster.append((event, ends.count - 1))
            }
        }
        close()
        return result
    }
}

private struct EventBlock: View {
    let event: HubEvent
    let color: Color
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(color).frame(width: 2.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.displayTitle)
                    .font(.system(size: 11, weight: .semibold, design: .serif))
                    .italic(event.isPlanned)
                    .foregroundStyle(AlignmentTheme.textPrimary)
                if event.end.timeIntervalSince(event.start) >= 45 * 60 {
                    Text(event.start.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 9.5)).foregroundStyle(AlignmentTheme.textSecondary)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1.5)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ZStack { Color.white; color.opacity(isSelected ? 0.3 : 0.13) })
        .clipped()
        .contentShape(Rectangle())
        .help(event.displayTitle)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Side panels

private struct PanelHeader: View {
    let title: String
    let close: () -> Void

    var body: some View {
        HStack {
            SectionLabel(title)
            Spacer()
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                .buttonStyle(LinkStyle(color: AlignmentTheme.textSecondary))
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
        }
    }
}

private struct TimeFields: View {
    @Binding var start: Date
    @Binding var end: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DatePicker("Start", selection: $start)
            DatePicker("End", selection: $end)
        }
        .datePickerStyle(.compact)
        .font(.alignmentCaption)
        .foregroundStyle(AlignmentTheme.textSecondary)
        // Moving the start keeps the length.
        .onChange(of: start) { old, new in end = end.addingTimeInterval(new.timeIntervalSince(old)) }
    }
}

private struct GoalPicker: View {
    @Environment(HubModel.self) private var model
    @Binding var goalId: String?

    var body: some View {
        Picker("Goal", selection: $goalId) {
            Text("None").tag(String?.none)
            ForEach(model.goals) { Text($0.title).tag(Optional($0.id)) }
        }
        .labelsHidden()
    }
}

private struct EventPanel: View {
    @Environment(HubModel.self) private var model
    let event: HubEvent
    let close: () -> Void
    @State private var start: Date
    @State private var end: Date
    @State private var goalId: String?
    @State private var isDeleting = false

    init(event: HubEvent, close: @escaping () -> Void) {
        self.event = event
        self.close = close
        _start = State(initialValue: event.start)
        _end = State(initialValue: event.end)
        _goalId = State(initialValue: event.goalId)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelHeader(title: event.isPlanned ? "Planned block" : "Event", close: close)
            Text(event.displayTitle)
                .font(.alignmentHeadline)
                .foregroundStyle(AlignmentTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if event.isAllDay || !model.canEditCalendar {
                Text(event.isAllDay
                    ? "All day, \(event.start.formatted(date: .abbreviated, time: .omitted))"
                    : "\(event.start.formatted(.dateTime.weekday(.wide))), \((event.start..<event.end).formatted(date: .omitted, time: .shortened))")
                    .font(.alignmentCaption).foregroundStyle(AlignmentTheme.textSecondary)
            } else {
                TimeFields(start: $start, end: $end)
                if start != event.start || end != event.end {
                    Button("Save time") { Task { await model.move(event, start: start, end: end) } }
                        .buttonStyle(EditorialButtonStyle())
                        .disabled(end <= start)
                }
            }
            if !event.isAllDay, !model.goals.isEmpty {
                Field(label: "Counts toward (all events with this title)") { GoalPicker(goalId: $goalId) }
                    .onChange(of: goalId) { _, new in Task { await model.setGoal(new, for: event) } }
            }
            if model.canEditCalendar {
                Button("Delete") { isDeleting = true }.buttonStyle(LinkStyle(color: AlignmentTheme.bad))
            }
        }
        .confirmationDialog("Delete \"\(event.displayTitle)\"?", isPresented: $isDeleting) {
            Button("Delete from Calendar", role: .destructive) {
                close()
                Task { await model.delete(event) }
            }
        } message: {
            Text("This removes it from your calendar on every device. If it repeats, only this one goes.")
        }
    }
}

private struct BlockPanel: View {
    @Environment(HubModel.self) private var model
    let close: () -> Void
    @State private var title = ""
    @State private var start: Date
    @State private var end: Date
    @State private var goalId: String?
    @FocusState private var isNaming: Bool

    init(start: Date, close: @escaping () -> Void) {
        self.close = close
        _start = State(initialValue: start)
        _end = State(initialValue: start.addingTimeInterval(3600))
    }

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelHeader(title: "New block", close: close)
            LineField(prompt: "Title", text: $title).focused($isNaming)
            if !model.goals.isEmpty {
                Field(label: "Goal") { GoalPicker(goalId: $goalId) }
                    .onChange(of: goalId) { old, new in
                        let goal = model.goals.first { $0.id == new }
                        // Fill in the title and length unless they've typed one.
                        if title.isEmpty || title == model.goals.first(where: { $0.id == old })?.title { title = goal?.title ?? "" }
                        if let minutes = goal?.timeCommitmentMinutes { end = start.addingTimeInterval(Double(minutes) * 60) }
                    }
            }
            TimeFields(start: $start, end: $end)
            Button("Add to calendar") {
                Task { if await model.addBlock(name, start: start, end: end, goalId: goalId) { close() } }
            }
            .buttonStyle(EditorialButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(name.isEmpty || end <= start)
            .opacity(name.isEmpty || end <= start ? 0.35 : 1)
        }
        .onAppear { isNaming = true }
    }
}
