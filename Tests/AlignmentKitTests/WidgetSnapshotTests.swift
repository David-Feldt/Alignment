import SwiftUI
import XCTest
@testable import AlignmentKit

final class WidgetSnapshotTests: XCTestCase {
    private let day = DateKey.date(from: "2026-03-04")!
    private func at(_ hour: Double) -> Date { day.addingTimeInterval(hour * 3600) }

    func testYesterdaysSleepAndAppsDoNotShowToday() {
        let snapshot = WidgetSnapshot.sample(now: at(14))
        XCTAssertFalse(snapshot.sleep(on: at(23)).isEmpty)
        XCTAssertTrue(snapshot.sleep(on: at(25)).isEmpty)
        XCTAssertTrue(snapshot.sessions(onMac: true, on: at(25)).isEmpty)
    }

    func testTotalCountsOverlapsOnceAndStaysInBounds() {
        let intervals = [DateInterval(start: at(1), end: at(3)), DateInterval(start: at(2), end: at(4)), DateInterval(start: at(-1), end: at(0.5))]
        XCTAssertEqual(WidgetSnapshot.total(intervals), 4.5 * 3600)
        XCTAssertEqual(WidgetSnapshot.total(intervals, within: DateInterval(start: at(0), end: at(24))), 3.5 * 3600)
    }

    @MainActor
    func testPublisherUsesTheMacsDayAndJoinsTheNightAcrossMidnight() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "widget-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let storage = StorageService(defaults: defaults, directory: directory)
        storage.initialize()
        storage.hubDays = [
            "2026-03-03": HubDayTime(day: "2026-03-03", sleep: [
                DateInterval(start: at(-24), end: at(-17)), DateInterval(start: at(-1), end: at(0)),
            ], sessions: []),
            "2026-03-04": HubDayTime(day: "2026-03-04", sleep: [DateInterval(start: at(0), end: at(7))], sessions: [
                .init(onMac: true, app: "Xcode", purpose: .productive, start: at(9), end: at(10)),
            ]),
        ]
        let snapshot = await WidgetPublisher.make(
            storage: storage, calendar: CalendarService(), health: HealthService(), now: at(14)
        )
        storage.flush()
        XCTAssertEqual(WidgetSnapshot.total(snapshot.sleep), 8 * 3600)
        XCTAssertEqual(snapshot.sessions, [.init(onMac: true, purpose: .productive, start: at(9), end: at(10))])
        XCTAssertNil(snapshot.events, "no calendar access is not an empty calendar")
    }

    /// Set WIDGET_RENDER to a folder to look at the widget without a phone.
    @MainActor
    func testRenders() throws {
        guard let folder = ProcessInfo.processInfo.environment["WIDGET_RENDER"] else { throw XCTSkip("WIDGET_RENDER isn't set") }
        let sample = WidgetSnapshot.sample(now: at(14))
        var long = sample
        long.goals[0].title = "Exercise with a friend"
        long.goals[1].title = "Uninterrupted deep work every morning"
        long.goals += [.init(title: "Stretch", category: "relax", timesPerWeek: 7), .init(title: "Date night", category: "life", timesPerWeek: 1), .init(title: "Paint", category: "creative", timesPerWeek: 2)]
        for (name, snapshot, now) in [
            ("day", sample, at(14.5)), ("stale", long, at(20)), ("next-day", sample, at(32)), ("empty", nil, at(14)),
        ] as [(String, WidgetSnapshot?, Date)] {
            // Medium and large, on a small iPhone and a big one.
            for size in [(338, 158), (364, 170), (338, 354), (364, 382)].map({ CGSize(width: $0.0, height: $0.1) }) {
                let renderer = ImageRenderer(content: DayWidgetView(snapshot: snapshot, now: now, isLarge: size.height > 200)
                    .padding(16).frame(width: size.width, height: size.height).background(.white))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.cgImage)
                let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(Int(size.width))x\(Int(size.height)).png")
                let file = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(file, image, nil)
                XCTAssertTrue(CGImageDestinationFinalize(file))
            }
        }
    }
}
