import AlignmentKit
import XCTest
@testable import HubKit

final class GoogleHealthTests: XCTestCase {
    private var directory: URL!
    private var store: HubStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try HubStore(directory: directory)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func iso(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    func testReadsASleepSessionFromGoogle() throws {
        let night = try XCTUnwrap(GoogleHealth.Night(json: [
            "interval": ["startTime": "2026-12-13T03:58:00Z", "startUtcOffset": "-18000s",
                         "endTime": "2026-12-13T15:34:00.000Z", "endUtcOffset": "-18000s"],
            "summary": ["minutesAsleep": "684"],
        ]))
        XCTAssertEqual(night.minutesAsleep, 684)
        XCTAssertEqual(night.day, "2026-12-13")
    }

    /// Filed under the day you wake, using the time zone it was recorded in.
    func testNightsBelongToTheDayYouWake() {
        let est = -18000
        let late = GoogleHealth.Night(start: iso("2026-12-13T01:00:00Z"), end: iso("2026-12-13T05:00:00Z"), minutesAsleep: 240, endOffset: est)
        let evening = GoogleHealth.Night(start: iso("2026-12-13T23:00:00Z"), end: iso("2026-12-14T00:30:00Z"), minutesAsleep: 90, endOffset: est)
        XCTAssertEqual(late.day, "2026-12-13")  // ends at midnight local
        XCTAssertEqual(evening.day, "2026-12-14")  // a nap ending at 7:30pm counts for tomorrow
    }

    func testAddsNapsToTheNight() {
        let est = -18000
        let night = GoogleHealth.Night(start: iso("2026-12-13T04:00:00Z"), end: iso("2026-12-13T11:00:00Z"), minutesAsleep: 400, endOffset: est)
        let nap = GoogleHealth.Night(start: iso("2026-12-13T19:00:00Z"), end: iso("2026-12-13T20:00:00Z"), minutesAsleep: 50, endOffset: est)
        let days = GoogleHealth.days(from: [night, nap])
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days[0].sleepHours, 7.5)
        XCTAssertEqual(days[0].sleepStart, night.start)
        XCTAssertEqual(days[0].sleepEnd, nap.end)
    }

    /// The browser comes back to a real port on this Mac with the code.
    func testCatchesTheSignInCode() async throws {
        let catcher = try await LoopbackCatcher.start(state: "expected")
        XCTAssertNotEqual(catcher.port, 0)
        let base = "http://127.0.0.1:\(catcher.port)/"
        let (_, wrong) = try await URLSession.shared.data(from: URL(string: base + "?state=other&code=bad")!)
        XCTAssertEqual((wrong as? HTTPURLResponse)?.statusCode, 404)
        let (_, right) = try await URLSession.shared.data(from: URL(string: base + "?state=expected&code=good")!)
        XCTAssertEqual((right as? HTTPURLResponse)?.statusCode, 200)
        let code = try await catcher.code()
        XCTAssertEqual(code, "good")
    }

    func testReadsRollupValuesWhateverTheirNames() {
        XCTAssertEqual(GoogleHealth.Session.average(in: ["beatsPerMinuteAvg": "71.26", "beatsPerMinuteMax": 140]), 71.3)
        XCTAssertNil(GoogleHealth.Session.average(in: ["beatsPerMinuteMax": 140]))
        let levels: [String: Any] = ["activeMinutesRollupByActivityLevel": [
            ["activityLevel": "LIGHT", "activeMinutesSum": "30"], ["activityLevel": "VIGOROUS", "activeMinutesSum": 12],
        ]]
        XCTAssertEqual(GoogleHealth.Session.minutes(in: levels), 42)
        XCTAssertNil(GoogleHealth.Session.minutes(in: [String: Any]()))
    }

    func testFitbitWinsOverThePhoneButKeepsItsSteps() throws {
        _ = try store.apply(HubUpload(goals: [], focus: "", calendar: nil, health: [
            HubHealthDay(day: "2026-12-12", sleepHours: 3.1, sleepStart: iso("2026-12-12T09:18:00Z"),
                         sleepEnd: iso("2026-12-12T12:35:00Z"), steps: 6172, heartRateAvg: 80),
        ], decisions: [:]))
        try store.saveFitbit(
            sleep: [HubHealthDay(day: "2026-12-12", sleepHours: 7.2, sleepStart: iso("2026-12-12T06:56:00Z"), sleepEnd: iso("2026-12-12T14:14:00Z"))],
            daily: ["2026-12-12": (heartRate: 64, activeMinutes: nil)]
        )
        let day = try XCTUnwrap(try store.health(day: "2026-12-12"))
        XCTAssertEqual(day.sleepHours, 7.2)
        XCTAssertEqual(day.sleepStart, iso("2026-12-12T06:56:00Z"))
        XCTAssertEqual(day.heartRateAvg, 64)
        XCTAssertEqual(day.steps, 6172)

        // A night only Fitbit knows about still shows up.
        try store.saveFitbit(sleep: [HubHealthDay(day: "2026-12-09", sleepHours: 7.2)], daily: [:])
        XCTAssertEqual(try store.health(day: "2026-12-09")?.sleepHours, 7.2)

        try store.clearFitbit()
        XCTAssertEqual(try store.health(day: "2026-12-12")?.sleepHours, 3.1)
        XCTAssertNil(try store.health(day: "2026-12-09"))
    }
}
