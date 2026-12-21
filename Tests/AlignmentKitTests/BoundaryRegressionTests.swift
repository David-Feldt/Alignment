import XCTest
@testable import AlignmentKit

final class BoundaryRegressionTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    func testSessionLengthRejectsOverflowWithoutCrashing() {
        for input in ["999999999999999999999999", String(Double(Int.max)), "1e300", "nan", "inf"] {
            XCTAssertNil(GoalNumberField.int(from: input), input)
        }
        XCTAssertEqual(GoalNumberField.int(from: "29.6"), 30)
        XCTAssertNil(GoalNumberField.int(from: "0.1"), "Rounding must not create a zero-length session")
    }

    func testLargeTargetCanRenderAndRoundTripWithoutIntegerConversion() {
        for value in [Double(Int.max), 1e24, Double.greatestFiniteMagnitude] {
            let text = GoalNumberField.text(from: value)
            XCTAssertEqual(GoalNumberField.double(from: text), value)
            XCTAssertFalse(GoalRow.format(value).isEmpty)
        }
        XCTAssertEqual(GoalNumberField.text(from: Double.infinity), "")
        XCTAssertEqual(GoalRow.format(.nan), "—")
    }

    func testInvalidDateKeysAreRejected() {
        for key in ["2026-02-30", "2026-bad-03-04", "2026-13-01", "2026-00-01",
                    "2026-01-00", "0000-01-01", "2026-3-04", "2026-03-4",
                    "2026--03-04", "2026-03-04-", "2025-02-29"] {
            XCTAssertNil(DateKey.date(from: key, calendar: calendar), key)
        }
        let leapDay = DateKey.date(from: "2028-02-29", calendar: calendar)
        XCTAssertNotNil(leapDay)
        XCTAssertEqual(calendar.component(.day, from: leapDay!), 29)
    }

    func testInvalidClocksAreRejected() {
        let day = DateKey.date(from: "2026-03-04", calendar: calendar)!
        for clock in ["09:junk:30", "09:30:extra", "9:30", "09:3", "24:00", "12:60",
                      "-1:00", "09::30", " 09:30", "09:30 "] {
            XCTAssertNil(DateKey.dateTime(on: day, clock: clock, calendar: calendar), clock)
        }
        for clock in ["00:00", "09:30", "23:59"] {
            let date = DateKey.dateTime(on: day, clock: clock, calendar: calendar)
            XCTAssertNotNil(date)
            XCTAssertTrue(calendar.isDate(date!, inSameDayAs: day))
        }
    }

    func testNonexistentDSTClockIsRejectedAndRepeatedClockStaysOnDate() {
        let spring = DateKey.date(from: "2026-03-08", calendar: calendar)!
        XCTAssertNil(DateKey.dateTime(on: spring, clock: "02:30", calendar: calendar))
        let fall = DateKey.date(from: "2026-11-01", calendar: calendar)!
        let repeated = DateKey.dateTime(on: fall, clock: "01:30", calendar: calendar)!
        XCTAssertTrue(calendar.isDate(repeated, inSameDayAs: fall))
        XCTAssertEqual(calendar.component(.hour, from: repeated), 1)
        XCTAssertEqual(calendar.timeZone.secondsFromGMT(for: repeated), -7 * 3600,
                       "Repeated clocks consistently use the first occurrence")
    }

    func testDayQueryIntervalsFollowLocalMidnightsAcrossDST() {
        for (key, hours) in [("2026-03-08", 23.0), ("2026-11-01", 25.0), ("2026-03-04", 24.0)] {
            let date = DateKey.date(from: key, calendar: calendar)!
            let interval = DateKey.dayInterval(for: date, calendar: calendar)
            XCTAssertEqual(interval.duration / 3600, hours)
            XCTAssertEqual(calendar.component(.hour, from: interval.start), 0)
            XCTAssertEqual(calendar.component(.hour, from: interval.end), 0)
            XCTAssertEqual(calendar.dateComponents([.day], from: interval.start, to: interval.end).day, 1)
        }
    }

    func testSleepWindowKeepsSixPMBoundariesAcrossDST() {
        for (key, hours) in [("2026-03-08", 23.0), ("2026-11-01", 25.0)] {
            let date = DateKey.date(from: key, calendar: calendar)!
            let window = SleepMath.window(for: date, calendar: calendar)
            XCTAssertEqual(calendar.component(.hour, from: window.start), 18)
            XCTAssertEqual(calendar.component(.hour, from: window.end), 18)
            XCTAssertTrue(calendar.isDate(window.end, inSameDayAs: date))
            XCTAssertEqual(window.duration / 3600, hours)
        }
    }

    func testSleepClipsAtLocalSixPMOnBothDSTTransitions() {
        for key in ["2026-03-08", "2026-11-01"] {
            let day = DateKey.date(from: key, calendar: calendar)!
            let start = calendar.date(bySettingHour: 17, minute: 30, second: 0, of: day)!
            let end = calendar.date(bySettingHour: 18, minute: 30, second: 0, of: day)!
            let clipped = SleepMath.clip([SleepSegment(start: start, end: end, stage: .light)],
                                         to: SleepMath.window(for: day, calendar: calendar))
            XCTAssertEqual(SleepMath.totalAsleepHours(clipped), 0.5)
        }
    }
}
