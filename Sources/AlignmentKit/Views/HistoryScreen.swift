import SwiftUI
import Charts

/// The trends view behind Review's chart button: one metric at a time across
/// the stored history.
public struct HistoryScreen: View {
    @Environment(AppState.self) private var state
    @State private var metric: Metric = .sleep

    public init() {}

    enum Metric: String, CaseIterable, Identifiable {
        case sleep, steps, booked

        var id: String { rawValue }

        var label: String {
            switch self {
            case .sleep: return "Sleep"
            case .steps: return "Steps"
            case .booked: return "Booked"
            }
        }

        var color: Color {
            switch self {
            case .sleep: return Color(hex: 0x2E5C7E)
            case .steps: return Color(hex: 0x7A9A6B)
            case .booked: return Color(hex: 0xB5654A)
            }
        }

        func value(_ point: DailyHistoryPoint) -> Double? {
            switch self {
            case .sleep: return point.sleepHours
            case .steps: return point.steps.map(Double.init)
            case .booked: return point.calendarHours
            }
        }
    }

    private var points: [DailyHistoryPoint] {
        state.history.filter { metric.value($0) != nil }
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Metric", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                AlignmentCard {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel("\(points.count) days")

                        if points.isEmpty {
                            Text("No data for this metric yet.")
                                .font(.alignmentCaption)
                                .foregroundStyle(AlignmentTheme.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
                        } else {
                            Chart(points) { point in
                                BarMark(
                                    x: .value("Day", point.date, unit: .day),
                                    y: .value(metric.label, metric.value(point) ?? 0)
                                )
                                .foregroundStyle(metric.color.opacity(0.85))
                                .cornerRadius(3)
                            }
                            .frame(height: 220)

                            if let average {
                                Text("Average: \(average)")
                                    .font(.alignmentCaption)
                                    .foregroundStyle(AlignmentTheme.textSecondary)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(AlignmentTheme.background)
        .navigationTitle("Trends")
        .inlineNavigationTitle()
    }

    private var average: String? {
        let values = points.compactMap { metric.value($0) }
        guard !values.isEmpty else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        switch metric {
        case .sleep: return String(format: "%.1f h", mean)
        case .steps: return Int(mean).formatted()
        case .booked: return String(format: "%.1f h booked", mean)
        }
    }
}
