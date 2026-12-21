import SwiftUI

/// A day's events laid out on an hour grid. Blocks this app generated ("[>] ")
/// are tinted and swipe-deletable so a generated plan can be pruned in place,
/// and faded once they're over so an old plan doesn't read as a new one.
struct DayTimeline: View {
    let events: [CalendarEvent]
    var onDelete: ((CalendarEvent) -> Void)?

    private var timed: [CalendarEvent] {
        events.filter { !$0.effectiveAllDay }.sorted { $0.start < $1.start }
    }

    private var allDay: [CalendarEvent] {
        events.filter(\.effectiveAllDay)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(allDay) { event in
                HStack(spacing: 10) {
                    Text("ALL DAY")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AlignmentTheme.textMuted)
                        .frame(width: 52, alignment: .trailing)
                    Text(event.title)
                        .font(.alignmentBody)
                        .foregroundStyle(AlignmentTheme.textPrimary)
                    Spacer(minLength: 0)
                }
            }

            if timed.isEmpty && allDay.isEmpty {
                Text("Nothing scheduled.")
                    .font(.alignmentCaption)
                    .foregroundStyle(AlignmentTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            }

            ForEach(Array(timed.enumerated()), id: \.element.id) { index, event in
                if index > 0 { Rule() }
                TimelineRow(event: event, onDelete: onDelete)
            }
        }
    }
}

struct TimelineRow: View {
    let event: CalendarEvent
    var onDelete: ((CalendarEvent) -> Void)?

    private var isGenerated: Bool { event.isGeneratedBlock }

    private func isPastBlock(at now: Date) -> Bool { isGenerated && event.end <= now }

    private var displayTitle: String {
        isGenerated ? String(event.title.dropFirst(4)) : event.title
    }

    var body: some View {
        // Re-checked each minute so a block fades as it ends, not on the next reload.
        TimelineView(.everyMinute) { context in
            row.opacity(isPastBlock(at: context.date) ? 0.4 : 1)
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(event.start.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AlignmentTheme.textPrimary)
                Text(event.end.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11))
                    .foregroundStyle(AlignmentTheme.textMuted)
            }
            .frame(width: 62, alignment: .trailing)

            Rectangle()
                .fill(isGenerated ? AlignmentTheme.accent : AlignmentTheme.border)
                .frame(width: isGenerated ? 2 : 0.5)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if isGenerated {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10))
                            .foregroundStyle(AlignmentTheme.accent)
                    }
                    Text(displayTitle)
                        .font(.alignmentBody)
                        .foregroundStyle(AlignmentTheme.textPrimary)
                }
                if let location = event.location, !location.isEmpty {
                    Text(location)
                        .font(.system(size: 11))
                        .foregroundStyle(AlignmentTheme.textMuted)
                }
            }

            Spacer(minLength: 0)

            if let onDelete {
                Button {
                    onDelete(event)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(AlignmentTheme.textMuted.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 9)
    }
}
