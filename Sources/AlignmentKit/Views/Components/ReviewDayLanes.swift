import SwiftUI

/// Actual intervals within the selected local day; daily totals are never
/// stretched into invented sessions. Drawn as the Mac draws them: its timing
/// when the Hub has sent the day, the phone's own otherwise.
struct ReviewDayLanes: View {
    @Environment(AppState.self) private var state
    @State private var pointer: Double?

    private struct Bar {
        let interval: DateInterval
        let color: Color
        /// What the caption says while the pointer is over it.
        let label: String
    }

    private var day: DateInterval { DateKey.dayInterval(for: state.selectedDate) }
    private var hubDay: HubDayTime? { state.hubDays[DateKey.string(from: state.selectedDate)] }

    private var sleep: [DateInterval] {
        if let hub = hubDay?.sleep, !hub.isEmpty { return hub }
        return SleepMath.merged(SleepMath.resolve(state.health?.sleepSegments ?? []).filter { $0.stage.isAsleep })
    }
    private var events: [CalendarEvent] { state.selectedDayEvents.filter { !$0.effectiveAllDay } }

    private func apps(onMac: Bool) -> [Bar] {
        (hubDay?.sessions ?? []).filter { $0.onMac == onMac && $0.end > $0.start }.map {
            Bar(
                interval: $0.interval, color: $0.purpose.color(onMac: onMac),
                label: "\($0.app) · \($0.purpose.rawValue) on \(onMac ? "Mac" : "iPhone")"
            )
        }
    }

    /// The Mac's record of this phone, or the phone's own when the Mac has none.
    private var phone: [Bar] {
        let hub = apps(onMac: false)
        if !hub.isEmpty { return hub }
        return (state.appUsage?.sessions ?? []).compactMap { session in
            session.end > session.start
                ? Bar(interval: DateInterval(start: session.start, end: session.end), color: AlignmentTheme.Activity.phone, label: "Phone use")
                : nil
        }
    }

    private var lanes: [(name: String, bars: [Bar])] {
        var lanes: [(String, [Bar])] = [
            ("Sleep", sleep.map { Bar(interval: $0, color: AlignmentTheme.Activity.sleep, label: "Asleep") }),
            ("Calendar", events.compactMap {
                $0.end > $0.start
                    ? Bar(interval: DateInterval(start: $0.start, end: $0.end), color: AlignmentTheme.Activity.calendar, label: $0.title)
                    : nil
            }),
        ]
        if hubDay != nil { lanes.append(("Mac", apps(onMac: true))) }
        lanes.append(("iPhone", phone))
        return lanes
    }

    var body: some View {
        let lanes = lanes
        AlignmentCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("Hour by hour")
                if hubDay != nil { legend }
                ForEach(lanes, id: \.name) { lane($0.name, bars: $0.bars) }
                HStack(spacing: 0) {
                    Color.clear.frame(width: 62, height: 1)
                    ForEach(0..<4, id: \.self) { index in
                        Text(day.start.addingTimeInterval(day.duration * Double(index) / 4).formatted(.dateTime.hour()))
                            .font(.system(size: 10))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .foregroundStyle(AlignmentTheme.textMuted)
                Text(caption(lanes))
                    .font(.alignmentByline)
                    .foregroundStyle(AlignmentTheme.textSecondary)
                if phone.isEmpty && hubDay == nil {
                    Text("Phone timing is unavailable. Daily totals may still appear above.")
                        .font(.alignmentByline).foregroundStyle(AlignmentTheme.textMuted)
                }
            }
        }
        .onChange(of: state.selectedDate) { _, _ in pointer = nil }
    }

    /// Mac blue beside iPhone orange for each purpose, as on the Mac.
    private var legend: some View {
        FlowRow {
            ForEach(ActivityPurpose.allCases) { purpose in
                HStack(spacing: 5) {
                    HStack(spacing: 1) {
                        Rectangle().fill(purpose.color(onMac: true))
                        Rectangle().fill(purpose.color(onMac: false))
                    }
                    .frame(width: 13, height: 10)
                    Text(purpose.rawValue).font(.system(size: 11))
                }
            }
        }
        .foregroundStyle(AlignmentTheme.textSecondary)
    }

    private func lane(_ name: String, bars: [Bar]) -> some View {
        HStack(spacing: 0) {
            Text(name).font(.alignmentByline)
                .foregroundStyle(AlignmentTheme.textSecondary)
                .frame(width: 62, alignment: .leading)
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(AlignmentTheme.surfaceLight))
                for bar in bars {
                    let start = max(bar.interval.start, day.start)
                    let end = min(bar.interval.end, day.end)
                    guard end > start else { continue }
                    let x = start.timeIntervalSince(day.start) / day.duration * size.width
                    let width = end.timeIntervalSince(start) / day.duration * size.width
                    context.fill(
                        Path(CGRect(x: x, y: 0, width: max(0.75, width), height: size.height)),
                        with: .linearGradient(
                            Gradient(colors: [bar.color.opacity(0.5), bar.color.opacity(0.85), bar.color]),
                            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                }
                for index in 1..<4 {
                    let x = size.width * Double(index) / 4
                    context.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(AlignmentTheme.border))
                }
                if let pointer {
                    context.fill(Path(CGRect(x: pointer * size.width, y: 0, width: 1, height: size.height)), with: .color(AlignmentTheme.textPrimary))
                }
            }
            .frame(height: 24)
            .overlay {
                GeometryReader { proxy in
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            pointer = min(1, max(0, value.location.x / max(1, proxy.size.width)))
                        })
                }
            }
            .accessibilityLabel(name)
            .accessibilityValue(bars.isEmpty ? "No timing recorded" : bars.map {
                $0.interval.start.formatted(date: .omitted, time: .shortened) + " to " + $0.interval.end.formatted(date: .omitted, time: .shortened)
            }.joined(separator: ", "))
        }
    }

    private func caption(_ lanes: [(name: String, bars: [Bar])]) -> String {
        guard let pointer else { return "Touch a time to see recorded activity." }
        let moment = day.start.addingTimeInterval(pointer * day.duration)
        var parts = [moment.formatted(date: .omitted, time: .shortened)]
        for lane in lanes {
            for bar in lane.bars where bar.interval.start <= moment && moment < bar.interval.end && !parts.contains(bar.label) {
                parts.append(bar.label)
            }
        }
        if parts.count == 1 { parts.append("No activity recorded") }
        return parts.joined(separator: " · ")
    }
}

/// Lays its children out in rows, wrapping when the next one won't fit.
private struct FlowRow: Layout {
    var spacing: CGFloat = 12
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += row + rowSpacing
                x = 0
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += row + rowSpacing
                x = bounds.minX
                row = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
