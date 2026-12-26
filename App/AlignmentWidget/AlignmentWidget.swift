import AlignmentKit
import SwiftUI
import WidgetKit

@main
struct AlignmentWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "day", provider: DayProvider()) { entry in
            DayWidgetEntryView(entry: entry)
                // Ink on white paper in Dark Mode too, as in the app.
                .containerBackground(.white, for: .widget)
                .environment(\.colorScheme, .light)
        }
        .configurationDisplayName("Today")
        .description("Your sleep, calendar, Mac and iPhone hour by hour, with your goals.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct DayWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DayEntry

    var body: some View {
        DayWidgetView(snapshot: entry.snapshot, now: entry.date, isLarge: family == .systemLarge)
    }
}

struct DayEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

/// The app reloads this whenever it has something new. In between, the entries
/// move the time marker and start the next day, and with a mailbox the widget asks for the Mac's newest message itself.
struct DayProvider: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry { sample }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        completion(context.isPreview ? sample : DayEntry(date: Date(), snapshot: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        Task { completion(await timeline()) }
    }

    private func timeline() async -> Timeline<DayEntry> {
        let reader = WidgetMailbox.load()
        let reply = try? await reader?.latest(HubReply.self)
        let now = Date()
        // Loaded after the wait, in case the app saved something meanwhile.
        var snapshot = WidgetSnapshot.load()
        if let days = reply?.days, let sentAt = reply?.sentAt,
           snapshot?.update(with: days, sentAt: sentAt, now: now) == true { snapshot?.save() }
        let halfHours = (0...48).map { now.addingTimeInterval(Double($0) * 1800) }
        let dates = Set(halfHours + [DateKey.dayInterval(for: now).end]).sorted()
        return Timeline(
            entries: dates.map { DayEntry(date: $0, snapshot: snapshot) },
            // A request: iOS spaces these out as it sees fit.
            policy: reader == nil ? .atEnd : .after(now.addingTimeInterval(1800))
        )
    }

    /// Mid-afternoon, so the gallery shows a day with something in it.
    private var sample: DayEntry {
        let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(14.5 * 3600)
        return DayEntry(date: date, snapshot: .sample(now: date))
    }
}
