import SwiftUI
import Charts

/// A fixed two-week window ending on the day being reviewed.
struct ActivityGraph: View {
    @Environment(AppState.self) private var state

    private var end: Date { Calendar.current.startOfDay(for: state.selectedDate) }
    private var start: Date { Calendar.current.date(byAdding: .day, value: -13, to: end)! }
    private var allocations: [DayAllocation] {
        let days = state.history.filter { $0.date >= start && $0.date < end }
            .sorted { $0.date < $1.date }.map(DayAllocation.fromTotals)
            + [state.selectedDayAllocation]
        return days.map { day in
            var day = day
            day.mac = state.hubDays[DateKey.string(from: day.date)]?.macHours ?? 0
            return day
        }
    }

    var body: some View {
        AlignmentCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SectionLabel("Last 14 days")
                    Spacer()
                    if state.isSyncingHistory { ProgressView().controlSize(.mini) }
                }
                HStack(spacing: 12) {
                    ForEach(DayAllocation.Category.allCases) { category in
                        HStack(spacing: 4) {
                            Rectangle().fill(Self.color(for: category)).frame(width: 12, height: 2)
                            Text(category.label).font(.system(size: 11))
                        }
                    }
                }
                if allocations.contains(where: \.hasData) {
                    chart
                } else {
                    Text("No activity recorded yet.")
                        .font(.alignmentCaption).foregroundStyle(AlignmentTheme.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 190)
                }
                Text("Hours per day. Mac time comes from Alignment Hub. Today is still in progress.")
                    .font(.alignmentByline).foregroundStyle(AlignmentTheme.textSecondary)
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(allocations.filter(\.hasData)) { allocation in
                ForEach(allocation.segments) { segment in
                    LineMark(
                        x: .value("Day", allocation.date),
                        y: .value("Hours", segment.hours),
                        series: .value("Category", segment.category.label)
                    )
                    .foregroundStyle(Self.color(for: segment.category))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                    PointMark(x: .value("Day", allocation.date), y: .value("Hours", segment.hours))
                        .foregroundStyle(Self.color(for: segment.category))
                        .symbolSize(12)
                        .accessibilityLabel(segment.category.label)
                        .accessibilityValue("\(allocation.date.formatted(date: .abbreviated, time: .omitted)), \(Self.formatted(segment.hours))")
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...24)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 6, 12, 18, 24]) { value in
                AxisGridLine().foregroundStyle(AlignmentTheme.border)
                AxisValueLabel {
                    if let hour = value.as(Int.self) { Text("\(hour)h") }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 3)) { value in
                AxisValueLabel {
                    if let day = value.as(Date.self) { Text(day.formatted(.dateTime.month(.narrow).day())) }
                }
            }
        }
        .chartOverlay { chart in
            GeometryReader { proxy in
                Color.clear.contentShape(Rectangle()).onTapGesture { point in
                    guard let plot = chart.plotFrame, proxy[plot].contains(point),
                          let date: Date = chart.value(atX: point.x - proxy[plot].minX) else { return }
                    Task { await state.selectDate(Calendar.current.startOfDay(for: date)) }
                }
            }
        }
        .frame(height: 210)
    }

    static func formatted(_ hours: Double) -> String {
        PhoneTile.format(Int((hours * 60).rounded()))
    }

    static func color(for category: DayAllocation.Category) -> Color {
        switch category {
        case .sleep: return AlignmentTheme.Activity.sleep
        case .calendar: return AlignmentTheme.Activity.calendar
        case .phone: return AlignmentTheme.Activity.phone
        case .mac: return AlignmentTheme.Activity.mac
        }
    }
}
