import AlignmentKit
@testable import HubKit
import XCTest

final class HubDemoTests: XCTestCase {
    func testSeedsAMonthOfEverything() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try HubStore(directory: folder)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-18T22:00:00Z"))
        try HubDemo.seed(store, now: now)

        let month = DateInterval(start: now.addingTimeInterval(-30 * 86_400), end: now)
        let sessions = try store.sessions(in: month)
        XCTAssertTrue(sessions.contains { $0.device == .mac })
        XCTAssertTrue(sessions.contains { $0.device == .iphone })
        XCTAssertFalse(sessions.contains { $0.end > now }, "nothing in the future")
        XCTAssertEqual(store.goals.count, 3)
        XCTAssertTrue(try store.events(in: month).contains { $0.goalId != nil })
        XCTAssertNotNil(try store.health(day: DateKey.string(from: now))?.sleepHours)
    }
}
