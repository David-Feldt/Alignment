import SwiftUI

/// Four daily metrics above the hour-by-hour detail.
struct DayTiles: View {
    @Environment(AppState.self) private var state

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 20) {
            SleepTile(health: state.health)
            Tile(label: state.appUsage?.isLowerBound == true ? "Distracting apps" : "Phone") {
                HeroNumber(value: state.appUsage.map(PhoneTile.hero) ?? "—", color: AlignmentTheme.Activity.phone)
                if state.appUsage?.isLowerBound == true {
                    Text("At least, today so far").font(.alignmentByline).foregroundStyle(AlignmentTheme.textMuted)
                }
            }
            Tile(label: "Calendar") {
                HeroNumber(value: state.isCalendarConnected ? ActivityGraph.formatted(state.selectedDayAllocation.calendar) : "—", color: AlignmentTheme.Activity.calendar)
            }
            Tile(label: "Mac") {
                HeroNumber(
                    value: state.hubDays[DateKey.string(from: state.selectedDate)].map { ActivityGraph.formatted($0.macHours) } ?? "—",
                    color: AlignmentTheme.Activity.mac
                )
            }
        }
        .padding(.vertical, 8)
    }
}

struct SleepTile: View {
    let health: HealthSnapshot?

    var body: some View {
        Tile(label: "Sleep") {
            HeroNumber(value: health?.sleepHours.map { String(format: "%.1fh", $0) } ?? "—", color: AlignmentTheme.Activity.sleep)
                .accessibilityIdentifier("tile-sleep-hours")
            if let steps = health?.steps {
                Text("\(steps.formatted()) steps")
                    .font(.alignmentByline)
                    .foregroundStyle(AlignmentTheme.textSecondary)
                    .accessibilityIdentifier("tile-sleep-steps")
            }
        }
    }
}

struct PhoneTile: View {
    let usage: AppUsageData?
    let isAvailable: Bool

    var body: some View {
        Tile(label: usage?.isLowerBound == true ? "Distracting apps" : "Phone") {
            HStack(alignment: .top, spacing: 12) {
                HeroNumber(value: usage.map(Self.hero) ?? "—", color: AlignmentTheme.Activity.phone)

                if let top = usage?.topApps, !top.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(top, id: \.name) { app in
                            HStack(spacing: 6) {
                                Text(app.name)
                                    .lineLimit(1)
                                    .font(.alignmentByline)
                                    .foregroundStyle(AlignmentTheme.textSecondary)
                                Spacer(minLength: 0)
                                Text(Self.format(app.minutes))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(AlignmentTheme.textPrimary)
                            }
                        }
                    }
                }
            }
            if let note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(AlignmentTheme.textMuted)
            }
        }
    }

    private var note: String? {
        if let usage {
            guard usage.isLowerBound else { return nil }
            return usage.totalScreenTimeMinutes > 0 ? "at least, today so far" : "today so far"
        }
        return isAvailable ? "Connect Screen Time in Settings" : "Not available on this device"
    }

    /// A floor reads "45m+", so it isn't mistaken for an exact total; below the
    /// first threshold we only know it's under that.
    static func hero(_ usage: AppUsageData) -> String {
        guard usage.isLowerBound else { return format(usage.totalScreenTimeMinutes) }
        guard usage.totalScreenTimeMinutes > 0 else {
            return "Under \(format(ScreenTimeService.thresholds[0]))"
        }
        return format(usage.totalScreenTimeMinutes) + "+"
    }

    static func format(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes)m" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }
}

struct Tile<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(label)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HeroNumber: View {
    let value: String
    var color: Color = AlignmentTheme.textPrimary

    var body: some View {
        Text(value)
            .font(.alignmentFigure)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(color)
    }
}
