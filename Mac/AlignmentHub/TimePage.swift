import AlignmentKit
import Charts
import HubKit
import SwiftUI

/// Where the time went: one day in detail, then the days around it.
struct TimePage: View {
    @Environment(HubModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageStepper(
                    label: dayLabel, isAway: model.canGoForward,
                    canGoBack: model.canGoBack, canGoForward: model.canGoForward, move: model.moveDay
                )
                .frame(maxWidth: .infinity)
                Problems()
                tiles
                if let day = model.picked { DayLanes(time: day) }
                trends
                apps("Most used, this day", model.picked?.screen.apps ?? [])
            }
            .frame(maxWidth: 1200)
            .padding(.horizontal, 36)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
    }

    private var dayLabel: String {
        let short = model.day.formatted(.dateTime.month(.abbreviated).day())
        if Calendar.current.isDateInToday(model.day) { return "Today · \(short)" }
        if Calendar.current.isDateInYesterday(model.day) { return "Yesterday · \(short)" }
        return "\(model.day.formatted(.dateTime.weekday(.wide))) · \(short)"
    }

    // MARK: - Tiles

    private var tiles: some View {
        let screen = model.picked?.screen, health = model.picked?.health
        return HStack(alignment: .top, spacing: 20) {
            tile("Mac", recorded(screen?.mac), DayTime.Kind.mac.color)
            divider
            tile("iPhone", recorded(screen?.iphone), DayTime.Kind.iphone.color)
            divider
            tile("Sleep", recorded(health?.sleepHours.map { $0 * 60 }), DayTime.Kind.sleep.color, note: health?.steps.map { "\($0.formatted()) steps" })
            divider
            tile("Calendar", recorded(model.picked.map { $0.bookedHours * 60 }), DayTime.Kind.calendar.color)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var divider: some View { Rectangle().fill(AlignmentTheme.border).frame(width: 0.5) }

    private func tile(_ label: String, _ value: String, _ color: Color, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(label)
            Text(value).font(.alignmentFigure).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(color)
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(AlignmentTheme.textMuted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayAxis(every count: Int) -> some AxisContent {
        AxisMarks(values: .stride(by: .day, count: count)) { value in
            AxisValueLabel(centered: true) {
                if let day = value.as(Date.self) {
                    Text(day.formatted(.dateTime.month(.narrow)) + day.formatted(.dateTime.day()))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AlignmentTheme.textSecondary)
                }
            }
        }
    }

    // MARK: - Apps and trends

    private func apps(_ title: String, _ apps: [Report.AppTotal]) -> some View {
        AlignmentCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(title)
                if apps.isEmpty { EmptyNote("No app use recorded.") }
                AppList(apps: Array(apps.prefix(9)))
                Text("Right-click an app to change its activity type.")
                    .font(.system(size: 11)).foregroundStyle(AlignmentTheme.textMuted)
            }
        }
    }

    enum Trend: String, CaseIterable {
        case sleep = "Sleep", mac = "Mac", iphone = "iPhone", calendar = "Calendar"

        var color: Color {
            switch self {
            case .sleep: return DayTime.Kind.sleep.color
            case .mac: return DayTime.Kind.mac.color
            case .iphone: return DayTime.Kind.iphone.color
            case .calendar: return DayTime.Kind.calendar.color
            }
        }

        func value(_ time: DayTime) -> Double {
            switch self {
            case .sleep: return time.health?.sleepHours ?? 0
            case .mac: return time.screen.mac / 60
            case .iphone: return time.screen.iphone / 60
            case .calendar: return time.bookedHours
            }
        }
    }

    private struct TrendPoint: Identifiable {
        let day: Date
        let trend: Trend
        let hours: Double
        var id: String { "\(trend.rawValue)-\(day.timeIntervalSince1970)" }
    }

    /// Every day has a point, including zero when nothing was recorded.
    private var trendPoints: [TrendPoint] {
        Trend.allCases.flatMap { trend in
            model.days.map { time in
                TrendPoint(day: time.day.start, trend: trend, hours: trend.value(time))
            }
        }
    }

    private var trends: some View {
        let points = trendPoints
        return AlignmentCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SectionLabel("Last 30 days")
                    Spacer()
                    Text("Click a day to open it").font(.system(size: 11)).foregroundStyle(AlignmentTheme.textMuted)
                }
                HStack(spacing: 22) {
                    ForEach(Trend.allCases, id: \.self) { trend in
                        HStack(spacing: 6) {
                            Rectangle().fill(trend.color).frame(width: 18, height: 2)
                            Text(trend.rawValue).font(.alignmentByline)
                        }
                    }
                }
                if points.isEmpty {
                    EmptyNote("Nothing recorded yet.").frame(height: 230)
                } else {
                    Chart(points) { point in
                        LineMark(
                            x: .value("Day", point.day), y: .value("Hours", point.hours),
                            series: .value("Category", point.trend.rawValue)
                        )
                        .foregroundStyle(point.trend.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                        .accessibilityLabel(point.trend.rawValue)
                        .accessibilityValue("\(point.day.formatted(date: .abbreviated, time: .omitted)), \(duration(point.hours * 60))")
                        PointMark(x: .value("Day", point.day), y: .value("Hours", point.hours))
                            .foregroundStyle(point.trend.color)
                            .symbolSize(12)
                            .accessibilityHidden(true)
                    }
                    .chartYScale(domain: 0...max(12, points.map(\.hours).max() ?? 12))
                    .chartXScale(domain: (model.days.first?.day.start ?? model.day)...(model.days.last?.day.start ?? model.day.addingTimeInterval(86400)))
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                            AxisGridLine().foregroundStyle(AlignmentTheme.border)
                            AxisValueLabel {
                                if let hours = value.as(Double.self) { Text("\(hours.formatted())h") }
                            }
                            .foregroundStyle(AlignmentTheme.textMuted)
                        }
                    }
                    .chartXAxis { dayAxis(every: 5) }
                    .chartOverlay { chart in
                        GeometryReader { proxy in
                            Color.clear.contentShape(Rectangle()).onTapGesture { point in
                                guard let plot = chart.plotFrame, proxy[plot].contains(point) else { return }
                                if let date: Date = chart.value(atX: point.x - proxy[plot].minX) { model.pickDay(date) }
                            }
                        }
                    }
                    .frame(height: 230)
                }
                Text("Hours per day. Nothing recorded shows as 0. Activities can overlap; today is still in progress.")
                    .font(.alignmentByline).foregroundStyle(AlignmentTheme.textSecondary)
            }
        }
    }
}

/// The day from midnight to midnight, one lane per source, so a late-night
/// scroll or a meeting spent on the phone is visible at a glance.
struct DayLanes: View {
    @Environment(HubModel.self) private var model
    let time: DayTime
    @State private var pointer: Double?

    private static let labelWidth: CGFloat = 70

    var body: some View {
        AlignmentCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel("Hour by hour")
                    Spacer()
                    Text(caption).font(.system(size: 11)).monospacedDigit().lineLimit(1)
                        .foregroundStyle(AlignmentTheme.textSecondary)
                }
                HStack(spacing: 16) {
                    ForEach(ActivityPurpose.allCases) { purpose in
                        HStack(spacing: 5) {
                            HStack(spacing: 1) {
                                Rectangle().fill(purpose.color(on: .mac))
                                Rectangle().fill(purpose.color(on: .iphone))
                            }
                            .frame(width: 13, height: 10)
                            Text(purpose.rawValue).font(.system(size: 11))
                        }
                    }
                }
                .foregroundStyle(AlignmentTheme.textSecondary)
                lane(.sleep, time.sleep.map { ($0, DayTime.Kind.sleep.color) })
                lane(.calendar, time.events.map { (DateInterval(start: $0.start, end: $0.end), eventColor($0)) })
                lane(.mac, apps(.mac))
                lane(.iphone, apps(.iphone))
                HStack(spacing: 0) {
                    Color.clear.frame(width: Self.labelWidth, height: 1)
                    ForEach(0..<8, id: \.self) { index in
                        Text(time.day.start.addingTimeInterval(time.day.duration * Double(index) / 8).formatted(.dateTime.hour()))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AlignmentTheme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    /// Blue on the Mac, orange on the iPhone, darker the more purposeful.
    private func apps(_ device: Device) -> [(DateInterval, Color)] {
        time.sessions.filter { $0.device == device }.map { ($0.interval, model.color($0.app, on: device)) }
    }

    private func eventColor(_ event: HubEvent) -> Color {
        DayTime.Kind.calendar.color
    }

    private func lane(_ kind: DayTime.Kind, _ bars: [(interval: DateInterval, color: Color)]) -> some View {
        HStack(spacing: 0) {
            Text(kind.rawValue).font(.alignmentByline).foregroundStyle(AlignmentTheme.textSecondary)
                .frame(width: Self.labelWidth, alignment: .leading)
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(AlignmentTheme.surfaceLight))
                for (interval, color) in bars {
                    let from = max(0, interval.start.timeIntervalSince(time.day.start) / time.day.duration)
                    let to = min(1, interval.end.timeIntervalSince(time.day.start) / time.day.duration)
                    let bar = CGRect(x: from * size.width, y: 0, width: max(0.75, (to - from) * size.width), height: size.height)
                    context.fill(Path(bar), with: .linearGradient(
                        Gradient(colors: [color.opacity(0.5), color.opacity(0.85), color]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: size.height)
                    ))
                }
                for index in 1..<8 {
                    let x = size.width * Double(index) / 8
                    context.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(AlignmentTheme.border))
                }
                if let pointer {
                    context.fill(Path(CGRect(x: pointer * size.width, y: 0, width: 1, height: size.height)), with: .color(AlignmentTheme.ruleStrong))
                }
            }
            .frame(height: 22)
            .overlay(GeometryReader { proxy in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    if case .active(let point) = phase { pointer = min(1, max(0, point.x / proxy.size.width)) } else { pointer = nil }
                }
            })
            .accessibilityLabel(kind.rawValue)
            .accessibilityValue(recorded(bars.reduce(0) { $0 + $1.interval.duration } / 60))
        }
    }

    /// What was going on under the pointer.
    private var caption: String {
        guard let pointer else { return "Point at a time to see what was open" }
        let moment = time.day.start.addingTimeInterval(pointer * time.day.duration)
        var parts = [moment.formatted(date: .omitted, time: .shortened)]
        if time.sleep.contains(where: { $0.contains(moment) }) { parts.append("Asleep") }
        parts += time.events.filter { $0.start <= moment && $0.end > moment }.map(\.displayTitle)
        parts += time.sessions.filter { $0.start <= moment && $0.end > moment }.map { "\(displayName($0.app)) · \(model.purpose($0.app).rawValue) on \($0.device.label)" }
        return parts.joined(separator: " · ")
    }
}
