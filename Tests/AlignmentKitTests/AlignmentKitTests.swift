import XCTest
@testable import AlignmentKit

final class DateKeyTests: XCTestCase {
    func testRoundTrip() {
        let date = DateKey.date(from: "2026-03-04")
        XCTAssertNotNil(date)
        XCTAssertEqual(DateKey.string(from: date!), "2026-03-04")
    }

    func testDateTimeFromClock() {
        let day = DateKey.date(from: "2026-03-04")!
        let at = DateKey.dateTime(on: day, clock: "09:30")!
        let parts = Calendar.current.dateComponents([.hour, .minute], from: at)
        XCTAssertEqual(parts.hour, 9)
        XCTAssertEqual(parts.minute, 30)
        XCTAssertEqual(DateKey.clock(from: at), "09:30")
    }

    func testRejectsMalformedKey() {
        XCTAssertNil(DateKey.date(from: "not-a-date"))
        XCTAssertNil(DateKey.dateTime(on: Date(), clock: "9am"))
    }
}

final class EventCoverageTests: XCTestCase {
    func testQualifiersAreIgnored() {
        XCTAssertTrue(AppState.eventCovers(block: "Daily Reading", eventTitle: "Reading"))
        XCTAssertTrue(AppState.eventCovers(block: "Morning Gym session", eventTitle: "Gym"))
    }

    func testDistinctTitlesDoNotMatch() {
        XCTAssertFalse(AppState.eventCovers(block: "Reading", eventTitle: "Standup"))
    }

    func testEmptyAfterNormalizationDoesNotMatch() {
        XCTAssertFalse(AppState.eventCovers(block: "Daily", eventTitle: "Morning"))
    }
}

final class ModelTests: XCTestCase {
    func testGoalLabels() {
        let goal = Goal(
            title: "Exercise",
            goalType: .habit,
            timesPerPeriod: 3, period: .week,
            timeCommitmentMinutes: 90,
            preferredTimes: [.morning, .evening]
        )
        XCTAssertEqual(goal.scheduleLabel, "3 times a week · 1h 30m each")
        XCTAssertEqual(goal.timeCommitmentLabel, "1h 30m")
        XCTAssertEqual(goal.preferredTimesLabel, "Morning, Evening")
    }

    func testAllDayInferredFromLongSpan() {
        let start = Date()
        let event = CalendarEvent(
            id: "1",
            title: "Conference",
            start: start,
            end: start.addingTimeInterval(30 * 3600)
        )
        XCTAssertTrue(event.effectiveAllDay)
    }

    func testGeneratedBlockDetection() {
        let start = Date()
        let generated = CalendarEvent(id: "1", title: "[>] Deep work", start: start, end: start)
        let real = CalendarEvent(id: "2", title: "Deep work", start: start, end: start)
        XCTAssertTrue(generated.isGeneratedBlock)
        XCTAssertFalse(real.isGeneratedBlock)
    }

    func testTopAppsAreSortedAndCapped() {
        let usage = AppUsageData(
            date: Date(),
            appMinutes: ["A": 10, "B": 50, "C": 30, "D": 40],
            totalScreenTimeMinutes: 130,
            unlockCount: 12
        )
        XCTAssertEqual(usage.topApps.map(\.name), ["B", "D", "C"])
    }
}

final class MockDataTests: XCTestCase {
    func testMockIsDeterministicPerDay() {
        let day = DateKey.date(from: "2026-03-04")!
        XCTAssertEqual(MockData.health(for: day), MockData.health(for: day))
        XCTAssertEqual(MockData.events(for: day).map(\.title), MockData.events(for: day).map(\.title))
    }

    func testDifferentDaysDiffer() {
        let a = MockData.health(for: DateKey.date(from: "2026-03-04")!)
        let b = MockData.health(for: DateKey.date(from: "2026-03-05")!)
        XCTAssertNotEqual(a.steps, b.steps)
    }

    /// The mock stands in for real health data, so its numbers have to stay in
    /// plausible human ranges — an arithmetic slip here shows up as a wrong
    /// number on the dashboard, not a test failure, unless it's asserted.
    func testMockHealthStaysInPlausibleRanges() {
        for offset in 0..<60 {
            let day = Calendar.current.date(byAdding: .day, value: -offset, to: Date())!
            let health = MockData.health(for: day)
            XCTAssertNotNil(health.sleepHours)
            XCTAssertTrue((6.0...8.5).contains(health.sleepHours!), "sleep \(health.sleepHours!) out of range")
            XCTAssertTrue((4_000...12_000).contains(health.steps!), "steps \(health.steps!) out of range")
            XCTAssertTrue((20...80).contains(health.activeMinutes!))
            XCTAssertTrue((62.0...74.0).contains(health.heartRateAvg!))
        }
    }

    /// Sleep hours must equal the sleep segments the timeline draws.
    func testMockSleepSegmentsMatchReportedHours() {
        let day = DateKey.date(from: "2026-03-04")!
        let health = MockData.health(for: day)
        let segmentHours = health.sleepSegments!
            .reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) } / 3600
        XCTAssertEqual(segmentHours, health.sleepHours!, accuracy: 0.05)
    }

    func testEventsAreChronological() {
        let events = MockData.events(for: DateKey.date(from: "2026-03-04")!)
        XCTAssertEqual(events, events.sorted { $0.start < $1.start })
    }
}

final class StorageFlushTests: XCTestCase {
    /// Writes are queued, so without a flush the file may not exist yet — the
    /// shape of bug that loses a just-created goal if the app is killed.
    func testWritesAreReadableByAnotherInstanceAfterFlush() {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        let storage = StorageService(defaults: UserDefaults(suiteName: UUID().uuidString)!, directory: directory)
        storage.initialize()
        storage.saveGoal(Goal(id: "g1", title: "Read", goalType: .habit, ))
        storage.flush()

        let reloaded = StorageService(defaults: UserDefaults(suiteName: UUID().uuidString)!, directory: directory)
        reloaded.initialize()
        XCTAssertEqual(reloaded.getGoals().map(\.id), ["g1"])
    }
}

final class StorageServiceTests: XCTestCase {
    private func makeStorage() -> StorageService {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let storage = StorageService(defaults: defaults, directory: directory)
        storage.initialize()
        return storage
    }

    func testGoalRoundTrip() {
        let storage = makeStorage()
        let goal = Goal(id: "g1", title: "Read", goalType: .habit, )
        storage.saveGoal(goal)
        XCTAssertEqual(storage.getGoals().map(\.id), ["g1"])

        storage.deleteGoal(id: "g1")
        XCTAssertTrue(storage.getGoals().isEmpty)
    }

    /// The goals list is flat now, so an unstable order is visible as rows
    /// shuffling between launches.
    func testGoalOrderIsStableAcrossInstancesWhenCreatedAtTies() {
        let created = DateKey.date(from: "2026-01-01")!
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)

        func load() -> [String] {
            let storage = StorageService(
                defaults: UserDefaults(suiteName: UUID().uuidString)!,
                directory: directory
            )
            storage.initialize()
            return storage.getGoals().map(\.id)
        }

        let storage = StorageService(
            defaults: UserDefaults(suiteName: UUID().uuidString)!,
            directory: directory
        )
        storage.initialize()
        for id in ["c", "a", "d", "b"] {
            storage.saveGoal(Goal(id: id, title: id, goalType: .habit, createdAt: created))
        }
        storage.flush()

        XCTAssertEqual(load(), ["a", "b", "c", "d"])
        XCTAssertEqual(load(), load())
    }

    func testOlderGoalsSortBeforeNewerRegardlessOfID() {
        let storage = makeStorage()
        let old = DateKey.date(from: "2026-01-01")!
        let new = DateKey.date(from: "2026-02-01")!
        storage.saveGoal(Goal(id: "z", title: "old", goalType: .habit, createdAt: old))
        storage.saveGoal(Goal(id: "a", title: "new", goalType: .habit, createdAt: new))
        XCTAssertEqual(storage.getGoals().map(\.id), ["z", "a"])
    }

    /// Every move, with goals made in the same second and in different ones,
    /// lands where it was asked to and survives a reload.
    func testMovedGoalsKeepTheirPlace() {
        let base = DateKey.date(from: "2026-01-01")!
        for spacing in [0, 0.3, 60] {
            for from in 0..<4 {
                for to in 0..<4 {
                    let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
                    func open() -> StorageService {
                        let storage = StorageService(defaults: UserDefaults(suiteName: UUID().uuidString)!, directory: directory)
                        storage.initialize()
                        return storage
                    }
                    let storage = open()
                    for (index, id) in ["a", "b", "c", "d"].enumerated() {
                        storage.saveGoal(Goal(id: id, title: id, goalType: .habit, createdAt: base.addingTimeInterval(Double(index) * spacing)))
                    }
                    var expected = storage.getGoals().map(\.id)
                    let id = expected.remove(at: from)
                    expected.insert(id, at: to)
                    Goal.moving(id, to: to, in: storage.getGoals()).forEach(storage.saveGoal)
                    XCTAssertEqual(storage.getGoals().map(\.id), expected, "\(spacing)s apart, \(from) to \(to)")
                    storage.flush()
                    XCTAssertEqual(open().getGoals().map(\.id), expected, "reloaded")
                }
            }
        }
    }

    func testRepeatedMovesStayInOrderAndNewGoalsGoLast() {
        let base = DateKey.date(from: "2026-01-01")!
        var goals = (0..<4).map { Goal(id: "\($0)", title: "", goalType: .habit, createdAt: base.addingTimeInterval(Double($0) * 60)) }
        XCTAssertEqual(Goal.moving("3", to: 1, in: goals).map(\.id), ["3"], "only the moved goal changes")
        for _ in 0..<200 {
            var expected = goals.map(\.id)
            expected.insert(expected.remove(at: 3), at: 1)
            for goal in Goal.moving(goals[3].id, to: 1, in: goals) { goals[goals.firstIndex { $0.id == goal.id }!] = goal }
            goals = Goal.inOrder(goals)
            XCTAssertEqual(goals.map(\.id), expected)
        }
        goals.append(Goal(id: "new", title: "", goalType: .habit))
        XCTAssertEqual(Goal.inOrder(goals).last?.id, "new")
    }

    func testSeedOnlyRunsWhenEmpty() {
        let storage = makeStorage()
        XCTAssertTrue(storage.seedGoalsIfEmpty())
        XCTAssertFalse(storage.seedGoalsIfEmpty())
        XCTAssertEqual(storage.getGoals().count, MockData.goals().count)
    }

    func testHistoryRangeIsOldestFirst() {
        let storage = makeStorage()
        let today = Calendar.current.startOfDay(for: Date())
        for offset in 0..<3 {
            let day = Calendar.current.date(byAdding: .day, value: -offset, to: today)!
            storage.saveHistoryPoint(DailyHistoryPoint(date: day, sleepHours: Double(offset)))
        }
        let range = storage.historyRange(days: 7)
        XCTAssertEqual(range.count, 3)
        XCTAssertEqual(range, range.sorted { $0.date < $1.date })
    }
}


final class DayAllocationTests: XCTestCase {
    private let day = DateKey.date(from: "2026-03-04")!

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        DateKey.dateTime(on: day, clock: String(format: "%02d:%02d", hour, minute))!
    }

    func testBudgetAlwaysSumsTo24() {
        let cases = [
            DayAllocation(date: day, sleep: 8, calendar: 6, phone: 3),
            DayAllocation(date: day, sleep: 0, calendar: 0, phone: 0),
            DayAllocation(date: day, sleep: 20, calendar: 10, phone: 10),
        ]
        for allocation in cases {
            let total = allocation.sleep + allocation.calendar + allocation.phone + allocation.free
            XCTAssertEqual(total, 24, accuracy: 0.001)
        }
    }

    /// The trend draws Mac time, not the free-time guess.
    func testSegmentsShowMacInsteadOfFree() {
        var allocation = DayAllocation(date: day, sleep: 8, calendar: 2, phone: 1)
        allocation.mac = 5
        XCTAssertEqual(allocation.segments.map(\.category), [.sleep, .calendar, .phone, .mac])
        XCTAssertEqual(allocation.hours(for: .mac), 5)
        XCTAssertTrue(DayAllocation(date: day, sleep: 0, calendar: 0, phone: 0).segments.allSatisfy { $0.hours == 0 })
    }

    /// Raw totals can exceed a day once overlap is counted twice; the budget
    /// clamp has to degrade in priority order rather than overflow the bar.
    func testOverlongTotalsAreClampedInPriorityOrder() {
        let allocation = DayAllocation(date: day, sleep: 20, calendar: 10, phone: 10)
        XCTAssertEqual(allocation.sleep, 20)
        XCTAssertEqual(allocation.calendar, 4)
        XCTAssertEqual(allocation.phone, 0)
        XCTAssertEqual(allocation.free, 0)
    }

    func testNegativeInputsAreTreatedAsZero() {
        let allocation = DayAllocation(date: day, sleep: -5, calendar: 2, phone: 1)
        XCTAssertEqual(allocation.sleep, 0)
        XCTAssertEqual(allocation.free, 21, accuracy: 0.001)
    }

    /// A phone session inside a meeting is one hour of the day, not two.
    func testOverlappingIntervalsAreCountedOnce() {
        let allocation = DayAllocation.measured(
            date: day,
            events: [CalendarEvent(id: "1", title: "Standup", start: at(9), end: at(10))],
            sessions: [AppUsageSession(bundleId: "app", start: at(9, 15), end: at(9, 45))]
        )
        XCTAssertEqual(allocation.calendar, 1, accuracy: 0.001)
        XCTAssertEqual(allocation.phone, 0, accuracy: 0.001)
    }

    func testPhoneOutsideMeetingsStillCounts() {
        let allocation = DayAllocation.measured(
            date: day,
            events: [CalendarEvent(id: "1", title: "Standup", start: at(9), end: at(10))],
            sessions: [AppUsageSession(bundleId: "app", start: at(9, 30), end: at(10, 30))]
        )
        XCTAssertEqual(allocation.calendar, 1, accuracy: 0.001)
        XCTAssertEqual(allocation.phone, 0.5, accuracy: 0.001)
    }

    /// Sleep wins over a calendar block covering the same minutes.
    func testSleepTakesPriorityOverCalendar() {
        let allocation = DayAllocation.measured(
            date: day,
            sleepSegments: [SleepSegment(start: at(0), end: at(7), stage: .deep)],
            events: [CalendarEvent(id: "1", title: "Redeye landing", start: at(6), end: at(8))]
        )
        XCTAssertEqual(allocation.sleep, 7, accuracy: 0.001)
        XCTAssertEqual(allocation.calendar, 1, accuracy: 0.001)
    }

    func testAwakeSegmentsAreNotSleep() {
        let allocation = DayAllocation.measured(
            date: day,
            sleepSegments: [
                SleepSegment(start: at(0), end: at(6), stage: .light),
                SleepSegment(start: at(6), end: at(7), stage: .awake),
            ]
        )
        XCTAssertEqual(allocation.sleep, 6, accuracy: 0.001)
    }

    /// A night starting before midnight belongs to the day you wake up, so the
    /// reported total overrides what fits inside the clock window.
    func testReportedSleepOverridesInWindowMinutes() {
        let allocation = DayAllocation.measured(
            date: day,
            sleepSegments: [SleepSegment(start: at(0), end: at(7), stage: .deep)],
            sleepHours: 8.5
        )
        XCTAssertEqual(allocation.sleep, 8.5, accuracy: 0.001)
    }

    func testEventsOutsideTheDayAreIgnored() {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: day)!
        let allocation = DayAllocation.measured(
            date: day,
            events: [CalendarEvent(
                id: "1",
                title: "Yesterday",
                start: Calendar.current.date(byAdding: .hour, value: 9, to: yesterday)!,
                end: Calendar.current.date(byAdding: .hour, value: 10, to: yesterday)!
            )]
        )
        XCTAssertEqual(allocation.calendar, 0, accuracy: 0.001)
    }

    /// All-day events would swallow the whole bar.
    func testAllDayEventsAreExcluded() {
        let allocation = DayAllocation.measured(
            date: day,
            events: [CalendarEvent(id: "1", title: "Conference", start: at(0), end: at(23, 59), isAllDay: true)]
        )
        XCTAssertEqual(allocation.calendar, 0, accuracy: 0.001)
    }

    func testEmptyDayIsAllFreeAndFlaggedAsNoData() {
        let allocation = DayAllocation.measured(date: day)
        XCTAssertEqual(allocation.free, 24, accuracy: 0.001)
        XCTAssertFalse(allocation.hasData)
    }

    func testFromTotalsConvertsScreenTimeMinutes() {
        let allocation = DayAllocation.fromTotals(DailyHistoryPoint(
            date: day,
            sleepHours: 7.5,
            screenTimeMinutes: 90,
            calendarHours: 4
        ))
        XCTAssertEqual(allocation.sleep, 7.5, accuracy: 0.001)
        XCTAssertEqual(allocation.phone, 1.5, accuracy: 0.001)
        XCTAssertEqual(allocation.calendar, 4, accuracy: 0.001)
        XCTAssertEqual(allocation.free, 11, accuracy: 0.001)
    }
}


final class HistoryRefreshTests: XCTestCase {
    private let day = DateKey.date(from: "2026-03-04")!

    private func point(recorded: [HistorySource]?, sleep: Double? = nil) -> DailyHistoryPoint {
        DailyHistoryPoint(
            date: day,
            sleepHours: sleep,
            calendarHours: 3,
            calendarEventCount: 2,
            recordedSources: recorded?.map(\.rawValue)
        )
    }

    /// Granting Health has to backfill days recorded before access existed.
    func testDayRecordedWithoutHealthIsRefetchedOnceHealthConnects() {
        XCTAssertTrue(HistoryService.needsRefresh(point(recorded: [.calendar]), connected: [.calendar, .health]))
    }

    /// The case the field-presence check got wrong: in a DEBUG build a day
    /// written while disconnected is full of sample data, so it looks complete
    /// while actually predating the connection.
    func testDayFullOfSampleDataIsStillRefetchedOnceHealthConnects() {
        let sampleFilled = point(recorded: [], sleep: 7.5)
        XCTAssertTrue(HistoryService.needsRefresh(sampleFilled, connected: [.health]))
    }

    /// A genuinely sleepless night recorded while connected must not be
    /// refetched forever.
    func testDayRecordedWithHealthConnectedIsLeftAloneEvenWithNoSleep() {
        XCTAssertFalse(HistoryService.needsRefresh(point(recorded: [.health, .calendar], sleep: nil),
                                                   connected: [.health, .calendar]))
    }

    func testNothingConnectedNeverForcesRefetch() {
        XCTAssertFalse(HistoryService.needsRefresh(point(recorded: []), connected: []))
        XCTAssertFalse(HistoryService.needsRefresh(point(recorded: nil), connected: []))
    }

    /// A source going away doesn't invalidate what it already recorded.
    func testDisconnectingASourceDoesNotForceRefetch() {
        XCTAssertFalse(HistoryService.needsRefresh(point(recorded: [.health, .calendar]), connected: [.calendar]))
    }

    /// Points written before provenance existed refresh once, then carry a set.
    func testLegacyPointWithoutProvenanceRefreshesOnce() {
        XCTAssertTrue(HistoryService.needsRefresh(point(recorded: nil), connected: [.health]))
    }

    func testProvenanceSurvivesAStorageRoundTrip() {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        let storage = StorageService(defaults: UserDefaults(suiteName: UUID().uuidString)!, directory: directory)
        storage.initialize()
        storage.saveHistoryPoint(point(recorded: [.health, .calendar]))
        storage.flush()

        let reloaded = StorageService(defaults: UserDefaults(suiteName: UUID().uuidString)!, directory: directory)
        reloaded.initialize()
        XCTAssertEqual(reloaded.historyPoint(for: day)?.sources, [.health, .calendar])
    }
}


final class GoalNumberFieldTests: XCTestCase {
    /// Clearing the field has to mean "no target", not zero — the whole reason
    /// these are text-backed.
    func testEmptyMeansNoValue() {
        XCTAssertNil(GoalNumberField.double(from: ""))
        XCTAssertNil(GoalNumberField.double(from: "   "))
        XCTAssertNil(GoalNumberField.int(from: ""))
    }

    func testJunkIsRejectedRatherThanCoercedToZero() {
        XCTAssertNil(GoalNumberField.double(from: "abc"))
        XCTAssertNil(GoalNumberField.double(from: "8 hours"))
    }

    /// A zero or negative target is meaningless and would render as "0 steps".
    func testZeroAndNegativeAreRejected() {
        XCTAssertNil(GoalNumberField.double(from: "0"))
        XCTAssertNil(GoalNumberField.double(from: "-5"))
    }

    func testParsesWholeAndDecimalValues() {
        XCTAssertEqual(GoalNumberField.double(from: "8"), 8)
        XCTAssertEqual(GoalNumberField.double(from: "7.5"), 7.5)
        XCTAssertEqual(GoalNumberField.double(from: " 30 "), 30)
    }

    /// A European keyboard offers a comma decimal separator.
    func testAcceptsACommaDecimalSeparator() {
        XCTAssertEqual(GoalNumberField.double(from: "7,5"), 7.5)
    }

    func testIntRoundsRatherThanTruncates() {
        XCTAssertEqual(GoalNumberField.int(from: "29.6"), 30)
        XCTAssertEqual(GoalNumberField.int(from: "30"), 30)
    }

    func testRenderingDropsAPointlessDecimal() {
        XCTAssertEqual(GoalNumberField.text(from: 8.0), "8")
        XCTAssertEqual(GoalNumberField.text(from: 7.5), "7.5")
        XCTAssertEqual(GoalNumberField.text(from: Double?.none), "")
        XCTAssertEqual(GoalNumberField.text(from: 45), "45")
        XCTAssertEqual(GoalNumberField.text(from: Int?.none), "")
    }

    /// Round-tripping a stored goal through the field must not change it.
    func testRoundTripsEverySeededGoal() {
        for goal in MockData.goals() {
            XCTAssertEqual(
                GoalNumberField.int(from: GoalNumberField.text(from: goal.timeCommitmentMinutes)),
                goal.timeCommitmentMinutes
            )
        }
    }
}

@MainActor
final class PlanDateTests: XCTestCase {
    private let day = DateKey.date(from: "2026-09-25")!
    private func at(_ clock: String) -> Date { DateKey.dateTime(on: day, clock: clock)! }

    func testOpensOnTodayDuringTheDay() {
        XCTAssertEqual(AppState.defaultPlanDate(now: at("19:59")), day)
    }

    func testOpensOnTomorrowInTheEvening() {
        XCTAssertEqual(AppState.defaultPlanDate(now: at("20:00")), DateKey.date(from: "2026-09-26"))
    }

    /// Reopening the app the next morning moves off yesterday; a future day
    /// the user picked stays put.
    func testAPastPlanDateMovesOnButAFutureOneStays() {
        let storage = StorageService(
            defaults: UserDefaults(suiteName: UUID().uuidString)!,
            directory: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        )
        let state = AppState(storage: storage)

        state.planDate = DateKey.date(from: "2026-09-24")!
        state.refreshPlanDateIfPast(now: at("09:00"))
        XCTAssertEqual(state.planDate, day)

        state.planDate = DateKey.date(from: "2026-09-28")!
        state.refreshPlanDateIfPast(now: at("09:00"))
        XCTAssertEqual(state.planDate, DateKey.date(from: "2026-09-28"))
    }
}

final class GoalSuggestionsTests: XCTestCase {
    /// A suggestion under an unknown key would render as "Other" and drop
    /// out of its group.
    func testEverySuggestionHasAKnownCategoryAndALength() {
        let keys = Set(GoalCategory.all.map(\.key))
        for goal in GoalSuggestions.all {
            XCTAssertTrue(keys.contains(goal.category ?? ""), goal.title)
            XCTAssertNotNil(goal.timeCommitmentMinutes, goal.title)
        }
        XCTAssertEqual(Set(GoalSuggestions.all.map { $0.title.lowercased() }).count, GoalSuggestions.all.count)
    }

    func testAddedTitlesLeaveTheList() {
        let added = Goal(title: "read", goalType: .habit)
        let remaining = GoalSuggestions.remaining(given: [added])
        XCTAssertFalse(remaining.contains { $0.title == "Read" })
        XCTAssertEqual(remaining.count, GoalSuggestions.all.count - 1)
    }

    func testEachInstanceGetsItsOwnId() {
        let suggestion = GoalSuggestions.all[0]
        XCTAssertNotEqual(GoalSuggestions.instance(of: suggestion).id, GoalSuggestions.instance(of: suggestion).id)
    }
}

final class GoalSuggesterTests: XCTestCase {
    private func idea(_ title: String, category: String = "creative", times: Int = 3,
                      minutes: Int = 30, time: String = "evening") -> GoalSuggester.Idea {
        .init(title: title, why: "Fits your focus.", category: category,
              timesPerWeek: times, minutes: minutes, timeOfDay: time)
    }

    func testAGoodIdeaBecomesAPlannedGoal() {
        let goals = GoalSuggester.checked([idea("sketch.", times: 3, minutes: 32)], existing: [])
        XCTAssertEqual(goals.map(\.title), ["Sketch"])
        XCTAssertEqual(goals.first?.timesPerPeriod, 3)
        XCTAssertEqual(goals.first?.period, .week)
        XCTAssertEqual(goals.first?.timeCommitmentMinutes, 30, "rounded to the editor's 5 minutes")
        XCTAssertEqual(goals.first?.preferredTimes, [.evening])
        XCTAssertEqual(goals.first?.description, "Fits your focus.")
    }

    func testSevenAWeekIsDailyAndAnyTimeIsNoPreference() {
        let goal = GoalSuggester.checked([idea("Stretch", times: 7, time: "any")], existing: []).first
        XCTAssertEqual(goal?.period, .day)
        XCTAssertEqual(goal?.timesPerPeriod, 1)
        XCTAssertEqual(goal?.preferredTimes, [])
    }

    func testUnknownCategoriesAndLongTitlesAreDropped() {
        let goals = GoalSuggester.checked([
            idea("Sketch", category: "hobbies"),
            idea("Spend some quality time outside in nature every week"),
        ], existing: [])
        XCTAssertTrue(goals.isEmpty)
    }

    /// "Read more" is "Read" again; a fixed suggestion is already on screen.
    func testRepeatsOfGoalsAndFixedSuggestionsAreDropped() {
        let existing = [Goal(title: "Sketch", goalType: .habit)]
        let goals = GoalSuggester.checked([
            idea("sketch"), idea("Read more", category: "learning"), idea("Bake bread", category: "life"),
            idea("bake bread", category: "life"),
        ], existing: existing)
        XCTAssertEqual(goals.map(\.title), ["Bake bread"])
    }

    func testAtMostFourSurvive() {
        let ideas = ["Bake", "Garden", "Journal", "Swim", "Climb"].map { idea($0) }
        XCTAssertEqual(GoalSuggester.checked(ideas, existing: []).count, GoalSuggester.maxSuggestions)
    }

    func testPromptCarriesWhatTheModelGoesOn() {
        let text = GoalSuggester.prompt(.init(
            goals: [Goal(title: "Run", goalType: .habit, timesPerPeriod: 2, period: .week)],
            eventTitles: ["Pottery class"]
        ))
        XCTAssertFalse(text.contains("Focus"))
        XCTAssertTrue(text.contains("- Run — twice a week"))
        XCTAssertTrue(text.contains("- Pottery class"))
        XCTAssertTrue(text.contains("Already offered by the app: "))
    }

    func testNothingToGoOnSkipsTheModel() async {
        let suggestions = await GoalSuggester.suggest(.init(goals: [], eventTitles: []))
        XCTAssertNil(suggestions)
    }
}
