import XCTest
@testable import AlignmentKit

/// `HealthService` can't be exercised off-device, so every decision about what
/// counts as sleep lives in `SleepMath` and is tested here.
final class SleepMathTests: XCTestCase {
    private let day = DateKey.date(from: "2026-03-04")!

    private func at(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> Date {
        let base = Calendar.current.date(byAdding: .day, value: dayOffset, to: day)!
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: base)!
    }

    private func segment(_ start: Date, _ end: Date, _ stage: SleepSegment.Stage) -> SleepSegment {
        SleepSegment(start: start, end: end, stage: stage)
    }

    // MARK: - Stage mapping

    /// These are HealthKit's published raw values; a wrong mapping here silently
    /// reclassifies deep sleep as awake.
    func testStageMappingCoversEveryHealthKitValue() {
        XCTAssertEqual(SleepMath.stage(forSleepAnalysisValue: 0), .inBed)
        XCTAssertEqual(SleepMath.stage(forSleepAnalysisValue: 1), .light)  // asleepUnspecified
        XCTAssertEqual(SleepMath.stage(forSleepAnalysisValue: 2), .awake)
        XCTAssertEqual(SleepMath.stage(forSleepAnalysisValue: 3), .light)  // asleepCore
        XCTAssertEqual(SleepMath.stage(forSleepAnalysisValue: 4), .deep)
        XCTAssertEqual(SleepMath.stage(forSleepAnalysisValue: 5), .rem)
        XCTAssertNil(SleepMath.stage(forSleepAnalysisValue: 99))
    }

    func testOnlyRealStagesCountAsAsleep() {
        XCTAssertTrue(SleepSegment.Stage.light.isAsleep)
        XCTAssertTrue(SleepSegment.Stage.deep.isAsleep)
        XCTAssertTrue(SleepSegment.Stage.rem.isAsleep)
        XCTAssertFalse(SleepSegment.Stage.awake.isAsleep)
        XCTAssertFalse(SleepSegment.Stage.inBed.isAsleep)
    }

    // MARK: - Window

    /// A night belongs to the day you wake up.
    func testWindowRunsFromPreviousEveningToSixPM() {
        let window = SleepMath.window(for: day)
        XCTAssertEqual(window.start, at(18, dayOffset: -1))
        XCTAssertEqual(window.end, at(18))
    }

    func testWindowCapturesATypicalNight() {
        let window = SleepMath.window(for: day)
        XCTAssertTrue(window.contains(at(23, dayOffset: -1)))
        XCTAssertTrue(window.contains(at(3)))
        XCTAssertTrue(window.contains(at(7)))
    }

    // MARK: - Clipping

    func testSampleStraddlingTheWindowIsClippedNotDropped() {
        let window = SleepMath.window(for: day)
        let clipped = SleepMath.clip(
            [segment(at(16, dayOffset: -1), at(2), .light)],
            to: window
        )
        XCTAssertEqual(clipped.count, 1)
        XCTAssertEqual(clipped[0].start, window.start)
        XCTAssertEqual(clipped[0].end, at(2))
    }

    func testSampleOutsideTheWindowIsDropped() {
        let clipped = SleepMath.clip(
            [segment(at(20), at(23), .light)],  // the *next* night
            to: SleepMath.window(for: day)
        )
        XCTAssertTrue(clipped.isEmpty)
    }

    func testZeroLengthSampleIsDropped() {
        let clipped = SleepMath.clip([segment(at(3), at(3), .light)], to: SleepMath.window(for: day))
        XCTAssertTrue(clipped.isEmpty)
    }

    // MARK: - In-bed fallback

    /// An iPhone with no watch writes only `inBed`. Ignoring it would report
    /// zero sleep for everyone without a wearable.
    func testInBedIsUsedWhenItIsTheOnlySignal() {
        let resolved = SleepMath.resolve([segment(at(23, dayOffset: -1), at(7), .inBed)])
        XCTAssertEqual(resolved.count, 1)
        XCTAssertTrue(resolved[0].stage.isAsleep)
        XCTAssertEqual(SleepMath.totalAsleepHours(resolved), 8.0)
    }

    /// With a watch, `inBed` wraps the staged samples — counting both would add
    /// the whole night twice.
    func testInBedIsDiscardedWhenStagedSamplesExist() {
        let resolved = SleepMath.resolve([
            segment(at(23, dayOffset: -1), at(7), .inBed),
            segment(at(23, dayOffset: -1), at(2), .light),
            segment(at(2), at(4), .deep),
            segment(at(4), at(6, 30), .rem),
        ])
        XCTAssertFalse(resolved.contains { $0.stage == .inBed })
        XCTAssertEqual(SleepMath.totalAsleepHours(resolved), 7.5)
    }

    func testAwakeSegmentsAreNeverCounted() {
        let hours = SleepMath.totalAsleepHours([
            segment(at(23, dayOffset: -1), at(3), .light),
            segment(at(3), at(4), .awake),
            segment(at(4), at(7), .light),
        ])
        XCTAssertEqual(hours, 7.0)
    }

    // MARK: - Overlap

    /// A watch and a sleep app both recording the same night must not double it.
    func testOverlappingSamplesFromTwoSourcesAreMergedNotSummed() {
        let hours = SleepMath.totalAsleepHours([
            segment(at(23, dayOffset: -1), at(7), .light),
            segment(at(23, dayOffset: -1), at(7), .deep),
        ])
        XCTAssertEqual(hours, 8.0)
    }

    func testPartiallyOverlappingSamplesMergeIntoTheirUnion() {
        let hours = SleepMath.totalAsleepHours([
            segment(at(23, dayOffset: -1), at(3), .light),
            segment(at(2), at(7), .deep),
        ])
        XCTAssertEqual(hours, 8.0)
    }

    func testDisjointSamplesAreSummed() {
        let hours = SleepMath.totalAsleepHours([
            segment(at(23, dayOffset: -1), at(2), .light),
            segment(at(4), at(7), .deep),
        ])
        XCTAssertEqual(hours, 6.0)
    }

    func testTouchingSamplesDoNotDoubleCountTheBoundary() {
        let merged = SleepMath.merged([
            segment(at(1), at(2), .light),
            segment(at(2), at(3), .deep),
        ])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].duration, 2 * 3600)
    }

    func testNoSleepReturnsNilRatherThanZero() {
        XCTAssertNil(SleepMath.totalAsleepHours([]))
        XCTAssertNil(SleepMath.totalAsleepHours([segment(at(3), at(4), .awake)]))
    }

    // MARK: - Full pipeline

    func testNightlySleepClipsResolvesAndTotals() {
        let night = SleepMath.nightlySleep(
            from: [
                segment(at(16, dayOffset: -1), at(7), .inBed),   // starts before the window
                segment(at(23, dayOffset: -1), at(3), .light),
                segment(at(3), at(4), .awake),
                segment(at(4), at(7), .deep),
                segment(at(22), at(23), .light),                 // the next night
            ],
            for: day
        )
        XCTAssertEqual(night.hours, 7.0)
        XCTAssertFalse(night.segments.contains { $0.stage == .inBed })
        XCTAssertFalse(night.segments.contains { $0.start >= SleepMath.window(for: day).end })
    }

    /// An iPhone-only night should still report hours end to end.
    func testNightlySleepForAnInBedOnlyNight() {
        let night = SleepMath.nightlySleep(
            from: [segment(at(22, 30, dayOffset: -1), at(6, 30), .inBed)],
            for: day
        )
        XCTAssertEqual(night.hours, 8.0)
    }

    func testNightlySleepWithNoSamples() {
        let night = SleepMath.nightlySleep(from: [], for: day)
        XCTAssertNil(night.hours)
        XCTAssertTrue(night.segments.isEmpty)
    }

    /// The mock's segments must survive the real pipeline unchanged — otherwise
    /// the simulator shows numbers the device never would.
    func testMockSleepSurvivesThePipeline() {
        let health = MockData.health(for: day)
        let night = SleepMath.nightlySleep(from: health.sleepSegments ?? [], for: day)
        XCTAssertEqual(night.hours!, health.sleepHours!, accuracy: 0.05)
    }
}
