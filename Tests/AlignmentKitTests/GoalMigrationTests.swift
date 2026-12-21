import XCTest
@testable import AlignmentKit

/// Goals saved by earlier versions used `frequency`, plus a `targetValue` that
/// sometimes meant "the amount to reach" and sometimes "how long a session
/// takes". Decoding keeps the session lengths and retires the amounts.
final class GoalMigrationTests: XCTestCase {
    private func decode(_ fields: String) throws -> Goal {
        let json = """
        {"id":"g1","title":"A goal","goalType":"habit","isActive":true,\
        "createdAt":780000000,"preferredTimes":[],\(fields)}
        """
        return try JSONDecoder().decode(Goal.self, from: Data(json.utf8))
    }

    /// Due dates and the active switch are gone: a goal saved with them
    /// loads as an ordinary habit, and a paused one comes back like any other.
    func testOldDeadlineGoalLoadsAsAHabit() throws {
        let json = """
        {"id":"g1","title":"Ship","goalType":"deadline","isActive":false,\
        "deadline":790000000,"createdAt":780000000,"preferredTimes":[],\
        "kind":"scheduled","timesPerPeriod":5,"period":"week","days":"weekdays"}
        """
        let goal = try JSONDecoder().decode(Goal.self, from: Data(json.utf8))
        XCTAssertEqual(goal.goalType, .habit)
        XCTAssertEqual(goal.timesPerPeriod, 5)
    }

    /// Tallied goals are no longer supported: whatever shape they were
    /// saved in, they fail to decode as `Goal.Retired`.
    func testDailyHealthTargetIsRetired() {
        XCTAssertThrowsError(try decode("""
        "frequency":"daily","targetValue":8,"unit":"hours","metricKey":"sleep_hours"
        """)) { XCTAssert($0 is Goal.Retired) }
    }

    func testScreenTimeLimitIsRetired() {
        XCTAssertThrowsError(try decode("""
        "frequency":"daily","targetValue":180,"unit":"minutes","metricKey":"screen_time"
        """)) { XCTAssert($0 is Goal.Retired) }
    }

    func testBehaviourKindIsRetired() {
        XCTAssertThrowsError(try decode("""
        "kind":"behaviour","direction":"atLeast","targetValue":8,"timesPerPeriod":1,"period":"day","days":"any"
        """)) { XCTAssert($0 is Goal.Retired) }
    }

    func testAmountMeasureIsRetired() {
        XCTAssertThrowsError(try decode("""
        "measure":"amount","targetValue":8,"timesPerPeriod":1,"period":"day","days":"any"
        """)) { XCTAssert($0 is Goal.Retired) }
    }

    func testScheduledKindStillDecodes() throws {
        let goal = try decode("""
        "kind":"scheduled","timesPerPeriod":3,"period":"week","days":"any","timeCommitmentMinutes":30
        """)
        XCTAssertEqual(goal.scheduleLabel, "3 times a week · 30m each")
    }

    /// Storage drops retired goals and keeps the rest, rather than failing
    /// the whole file.
    func testStorageSkipsRetiredGoals() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json = """
        {"read":{"id":"read","title":"Read","goalType":"habit","createdAt":"2026-01-01T00:00:00Z",\
        "preferredTimes":[],"kind":"scheduled","timesPerPeriod":1,"period":"day","days":"any"},\
        "water":{"id":"water","title":"Water","goalType":"wellness","createdAt":"2026-01-01T00:00:00Z",\
        "preferredTimes":[],"kind":"behaviour","targetValue":8,"timesPerPeriod":1,"period":"day","days":"any"}}
        """
        try Data(json.utf8).write(to: directory.appendingPathComponent("goals.json"))
        let store = StorageService(defaults: UserDefaults(suiteName: UUID().uuidString)!, directory: directory)
        store.initialize()
        XCTAssertEqual(store.getGoals().map(\.id), ["read"])
    }

    func testMinutesTargetBecomesASessionLength() throws {
        let goal = try decode("""
        "frequency":"daily","targetValue":30,"unit":"minutes"
        """)
        XCTAssertEqual(goal.timeCommitmentMinutes, 30)
    }

    func testHoursTargetConvertsToMinutes() throws {
        let goal = try decode("""
        "frequency":"daily","targetValue":1.5,"unit":"hours"
        """)
        XCTAssertEqual(goal.timeCommitmentMinutes, 90)
    }

    func testDuplicateTargetAndSessionLengthKeepsTheSessionLength() throws {
        let goal = try decode("""
        "frequency":"everyFewDays","targetValue":30,"unit":"minutes","timeCommitmentMinutes":45
        """)
        XCTAssertEqual(goal.timeCommitmentMinutes, 45)
        XCTAssertEqual(goal.timesPerPeriod, 3)
        XCTAssertEqual(goal.period, .week)
    }

    func testStepsTargetIsRetired() {
        XCTAssertThrowsError(try decode("""
        "frequency":"daily","targetValue":10000,"unit":"steps"
        """)) { XCTAssert($0 is Goal.Retired) }
    }

    func testWeekdaysBecomesFiveTimesAWeek() throws {
        let goal = try decode("""
        "frequency":"weekdays","timeCommitmentMinutes":60
        """)
        XCTAssertEqual(goal.timesPerPeriod, 5)
        XCTAssertEqual(goal.period, .week)
        XCTAssertEqual(goal.days, .weekdays)
        XCTAssertEqual(goal.timesPerWeek, 5)
    }

    func testWeekendsBecomesTwiceAWeek() throws {
        let goal = try decode("""
        "frequency":"weekends","timeCommitmentMinutes":60
        """)
        XCTAssertEqual(goal.timesPerPeriod, 2)
        XCTAssertEqual(goal.days, .weekends)
    }

    func testGoalWithNoNumbersStillDecodes() throws {
        let goal = try decode("\"frequency\":\"daily\"")
        XCTAssertEqual(goal.scheduleLabel, "Daily")
    }

    func testMissingFrequencyDefaultsToDaily() throws {
        let goal = try decode("\"timeCommitmentMinutes\":20")
        XCTAssertEqual(goal.period, .day)
        XCTAssertEqual(goal.timesPerPeriod, 1)
    }

    func testNewShapeIsNotMigrated() throws {
        let goal = try decode("""
        "measure":"sessions","timesPerPeriod":4,"period":"week","days":"any","timeCommitmentMinutes":30
        """)
        XCTAssertEqual(goal.timesPerPeriod, 4)
        XCTAssertEqual(goal.period, .week)
    }

    func testRoundTripsThroughStorage() throws {
        let goal = Goal(title: "Read", goalType: .habit, timesPerPeriod: 3, period: .week,
                        days: .weekdays, timeCommitmentMinutes: 25, preferredTimes: [.evening])
        let data = try JSONEncoder().encode(goal)
        let decoded = try JSONDecoder().decode(Goal.self, from: data)
        XCTAssertEqual(decoded, goal)
    }

    // MARK: - Derived

    func testWeeklyCountScalesDailyGoals() {
        let daily = Goal(title: "g", goalType: .habit, timesPerPeriod: 2, period: .day)
        XCTAssertEqual(daily.timesPerWeek, 14)

        let weekdaysOnly = Goal(title: "g", goalType: .habit, period: .day, days: .weekdays)
        XCTAssertEqual(weekdaysOnly.timesPerWeek, 5)

        let weekly = Goal(title: "g", goalType: .habit, timesPerPeriod: 3, period: .week)
        XCTAssertEqual(weekly.timesPerWeek, 3)
    }

    func testFallsOnRespectsAllowedDays() {
        let saturday = DateKey.date(from: "2026-09-19")!
        let monday = DateKey.date(from: "2026-09-21")!
        let weekdays = Goal(title: "g", goalType: .habit, days: .weekdays)
        XCTAssertFalse(weekdays.fallsOn(saturday))
        XCTAssertTrue(weekdays.fallsOn(monday))
    }
}

/// Scheduled goals are set as once, twice, multiple times a week, or daily.
final class GoalFrequencyTests: XCTestCase {
    func testStoredSchedulesReadAsFrequencies() {
        XCTAssertEqual(GoalFrequency(timesPerPeriod: 1, period: .week), .once)
        XCTAssertEqual(GoalFrequency(timesPerPeriod: 2, period: .week), .twice)
        XCTAssertEqual(GoalFrequency(timesPerPeriod: 4, period: .week), .multiple)
        XCTAssertEqual(GoalFrequency(timesPerPeriod: 1, period: .day), .daily)
        XCTAssertEqual(GoalFrequency(timesPerPeriod: 3, period: .day), .daily)
    }

    func testFrequenciesStoreAsSchedules() {
        XCTAssert(GoalFrequency.once.schedule(keeping: 5) == (1, .week))
        XCTAssert(GoalFrequency.twice.schedule(keeping: 5) == (2, .week))
        XCTAssert(GoalFrequency.daily.schedule(keeping: 5) == (1, .day))
        // Multiple keeps a count in range and clamps one outside it.
        XCTAssert(GoalFrequency.multiple.schedule(keeping: 5) == (5, .week))
        XCTAssert(GoalFrequency.multiple.schedule(keeping: 1) == (3, .week))
        XCTAssert(GoalFrequency.multiple.schedule(keeping: 20) == (6, .week))
    }

    func testLabelsMatchThePicker() {
        XCTAssertEqual(Goal(title: "g", goalType: .habit, timesPerPeriod: 2, period: .week).scheduleLabel, "Twice a week")
        XCTAssertEqual(Goal(title: "g", goalType: .habit, period: .day).scheduleLabel, "Daily")
    }
}
