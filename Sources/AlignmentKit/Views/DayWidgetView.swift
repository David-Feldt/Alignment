import SwiftUI
import WidgetKit

/// The Home Screen widget: today's sleep, calendar, Mac and iPhone hour by
/// hour, over the goals and how many times a week each is meant to happen. The
/// lanes take whatever height the goals leave.
public struct DayWidgetView: View {
    /// Nil until the app has been opened once.
    private let snapshot: WidgetSnapshot?
    private let now: Date
    private let isLarge: Bool
    /// Anything but full colour keeps only each colour's opacity.
    @Environment(\.widgetRenderingMode) private var renderingMode

    public init(snapshot: WidgetSnapshot?, now: Date, isLarge: Bool = false) {
        self.snapshot = snapshot
        self.isLarge = isLarge
        self.now = now
    }

    private struct Bar {
        let interval: DateInterval
        let color: Color
        var opacity = 1.0
    }

    private static let nameWidth: CGFloat = 52
    private static let totalWidth: CGFloat = 48

    private var isFullColor: Bool { renderingMode == .fullColor }
    private var day: DateInterval { DateKey.dayInterval(for: now) }

    public var body: some View {
        if let snapshot {
            content(snapshot)
        } else {
            Text("Open Alignment to fill this in.")
                .font(.alignmentCaption)
                .foregroundStyle(AlignmentTheme.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let sleep = snapshot.sleep(on: now)
        let events = snapshot.events ?? []
        return VStack(alignment: .leading, spacing: isLarge ? 6 : 3) {
            header(snapshot)
            lane(
                "Sleep", bars: sleep.map { Bar(interval: $0, color: AlignmentTheme.Activity.sleep) },
                total: sleep.isEmpty ? nil : WidgetSnapshot.total(sleep)
            )
            lane(
                "Calendar", bars: events.map { Bar(interval: $0.interval, color: $0.category.map { GoalCategory.named($0).color } ?? AlignmentTheme.Activity.calendar) },
                total: snapshot.events == nil ? nil : WidgetSnapshot.total(events.map(\.interval), within: day)
            )
            deviceLane("Mac", onMac: true, snapshot)
            deviceLane("iPhone", onMac: false, snapshot)
            goals(snapshot.goals).padding(.top, 4)
        }
        .lineLimit(1)
    }

    private func header(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 0) {
            Text("TODAY").font(.system(size: 10, weight: .semibold)).tracking(1)
                .foregroundStyle(AlignmentTheme.textPrimary)
                .frame(width: Self.nameWidth, alignment: .leading)
            Group {
                ForEach(0..<4, id: \.self) { index in
                    Text(day.start.addingTimeInterval(day.duration * Double(index) / 4).formatted(.dateTime.hour()))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(freshness(snapshot))
                    .minimumScaleFactor(0.7)
                    .frame(width: Self.totalWidth, alignment: .trailing)
                    .accessibilityLabel("Mac and iPhone as of \(freshness(snapshot))")
            }
            .font(.system(size: 9))
            .foregroundStyle(AlignmentTheme.textMuted)
        }
    }

    // MARK: - Lanes

    private func deviceLane(_ name: String, onMac: Bool, _ snapshot: WidgetSnapshot) -> some View {
        let sessions = snapshot.sessions(onMac: onMac, on: now)
        let synced = syncedToday(snapshot)
        return lane(
            name,
            bars: sessions.map {
                Bar(
                    interval: $0.interval, color: $0.purpose.color(onMac: onMac),
                    opacity: isFullColor ? 1 : Self.opacity($0.purpose)
                )
            },
            total: sessions.isEmpty ? nil : WidgetSnapshot.total(sessions.map(\.interval), within: day),
            unknown: DateInterval(start: min(synced ?? day.start, now), end: now)
        )
    }

    /// `unknown` is time that has passed but not been heard about, which is
    /// left out of the track so it doesn't look like time with nothing in it.
    private func lane(_ name: String, bars: [Bar], total: TimeInterval?, unknown: DateInterval? = nil) -> some View {
        let amount = total.map { Goal.duration(Int(($0 / 60).rounded())) } ?? "—"
        return HStack(spacing: 0) {
            Text(name).font(.system(size: 11))
                .foregroundStyle(AlignmentTheme.textSecondary)
                .frame(width: Self.nameWidth, alignment: .leading)
            Canvas { context, size in
                func rect(_ interval: DateInterval) -> CGRect? {
                    guard let part = interval.intersection(with: day), part.duration > 0 else { return nil }
                    return CGRect(
                        x: part.start.timeIntervalSince(day.start) / day.duration * size.width, y: 0,
                        width: max(0.75, part.duration / day.duration * size.width), height: size.height
                    )
                }
                let track = isFullColor ? Color(hex: 0xEFEFEF) : Color.primary.opacity(0.15)
                var known = Path(CGRect(origin: .zero, size: size))
                if let gap = unknown.flatMap(rect) { known = known.subtracting(Path(gap)) }
                context.fill(known, with: .color(track))
                for bar in bars {
                    guard let rect = rect(bar.interval) else { continue }
                    context.fill(Path(rect), with: .color(bar.color.opacity(bar.opacity)))
                }
                let x = now.timeIntervalSince(day.start) / day.duration * size.width
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(AlignmentTheme.textPrimary))
            }
            Text(amount).font(.system(size: 11).monospacedDigit())
                .foregroundStyle(AlignmentTheme.textPrimary)
                .minimumScaleFactor(0.8)
                .frame(width: Self.totalWidth, alignment: .trailing)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(total == nil ? "No data" : amount)
    }

    private static func opacity(_ purpose: ActivityPurpose) -> Double {
        1 - 0.15 * Double(ActivityPurpose.allCases.firstIndex(of: purpose) ?? 0)
    }

    // MARK: - Goals

    @ViewBuilder
    private func goals(_ goals: [WidgetSnapshot.Goal]) -> some View {
        if isLarge {
            VStack(alignment: .leading, spacing: 7) {
                SectionLabel("Goals")
                columns(Array(goals.prefix(10)), size: 12)
            }
        } else {
            // One line when the names are short enough, or else two.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(goals.prefix(4).enumerated()), id: \.offset) { index, goal in
                        if index > 0 { Spacer(minLength: 10) }
                        HStack(spacing: 4) {
                            Text(goal.title).fontWeight(.medium).foregroundStyle(AlignmentTheme.textPrimary)
                            times(goal).foregroundStyle(GoalCategory.named(goal.category).color)
                        }
                        .fixedSize()
                        .accessibilityElement(children: .combine)
                    }
                    if goals.count < 4 { Spacer(minLength: 0) }
                }
                .font(.system(size: 11))
                columns(Array(goals.prefix(4)), size: 11)
            }
        }
    }

    private func columns(_ goals: [WidgetSnapshot.Goal], size: CGFloat) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: isLarge ? 7 : 2) {
            ForEach(Array(stride(from: 0, to: goals.count, by: 2)), id: \.self) { index in
                GridRow {
                    row(goals[index])
                    if index + 1 < goals.count { row(goals[index + 1]) } else { Color.clear.frame(height: 1) }
                }
            }
        }
        .font(.system(size: size))
    }

    private func row(_ goal: WidgetSnapshot.Goal) -> some View {
        HStack(spacing: 7) {
            Rectangle().fill(GoalCategory.named(goal.category).color).frame(width: 7, height: 7)
            Text(goal.title).foregroundStyle(AlignmentTheme.textPrimary)
            Spacer(minLength: 0)
            times(goal).foregroundStyle(AlignmentTheme.textSecondary).layoutPriority(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func times(_ goal: WidgetSnapshot.Goal) -> some View {
        Text("×\(goal.timesPerWeek)").fontWeight(.semibold).monospacedDigit()
            .accessibilityLabel("\(goal.timesPerWeek) times a week")
    }

    // MARK: - Freshness

    private func syncedToday(_ snapshot: WidgetSnapshot) -> Date? {
        snapshot.lastSync.flatMap { Calendar.current.isDate($0, inSameDayAs: now) ? $0 : nil }
    }

    /// About the Mac and iPhone lanes, the only ones that wait for a sync.
    private func freshness(_ snapshot: WidgetSnapshot) -> String {
        guard let last = snapshot.lastSync else { return "Not synced" }
        return syncedToday(snapshot) == nil
            ? last.formatted(.dateTime.month(.abbreviated).day())
            : last.formatted(date: .omitted, time: .shortened)
    }
}

public extension WidgetSnapshot {
    /// A made-up day for the widget gallery.
    static func sample(now: Date = Date()) -> WidgetSnapshot {
        let today = Calendar.current.startOfDay(for: now)
        func at(_ hour: Double) -> Date { today.addingTimeInterval(hour * 3600) }
        func event(_ category: String?, _ start: Double, _ end: Double) -> Event { .init(category: category, start: at(start), end: at(end)) }
        func session(_ onMac: Bool, _ purpose: ActivityPurpose, _ start: Double, _ end: Double) -> Session {
            .init(onMac: onMac, purpose: purpose, start: at(start), end: at(end))
        }
        return WidgetSnapshot(
            day: DateKey.string(from: now),
            sleep: [DateInterval(start: at(-0.5), end: at(6.75))],
            events: [event("productive", 9, 12), event(nil, 14, 15), event("activity", 17, 18)],
            sessions: [
                session(false, .relax, 7, 7.6), session(true, .productive, 9, 11.2), session(true, .communication, 11.2, 11.6),
                session(false, .communication, 12, 12.7), session(true, .browsing, 13, 13.4), session(true, .productive, 13.4, 14),
            ],
            lastSync: at(14.25),
            goals: [
                .init(title: "Exercise", category: "activity", timesPerWeek: 4),
                .init(title: "Deep work", category: "productive", timesPerWeek: 5),
                .init(title: "Read", category: "learning", timesPerWeek: 3),
                .init(title: "Call home", category: "social", timesPerWeek: 1),
            ]
        )
    }
}
