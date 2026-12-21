import XCTest
@testable import AlignmentKit

/// Maps known phrases to fixed vectors, so similarity is decided by the test.
private struct StubEmbedder: TextEmbedder {
    let table: [String: [Double]]
    func vector(for text: String) -> [Double]? {
        table.first { text.lowercased().contains($0.key) }?.value
    }
}

final class EventTaggerTests: XCTestCase {
    private let reading = Goal(id: "read", title: "Read every day", description: "A book", goalType: .habit, timeCommitmentMinutes: 20)
    private let gym = Goal(id: "gym", title: "Exercise", description: "Strength", goalType: .habit, timesPerPeriod: 3, period: .week, timeCommitmentMinutes: 30)

    private func event(_ id: String, _ title: String, notes: String? = nil) -> CalendarEvent {
        let start = DateKey.dateTime(on: DateKey.date(from: "2026-09-21")!, clock: "09:00")!
        return CalendarEvent(id: id, title: title, start: start, end: start.addingTimeInterval(1800), notes: notes)
    }

    private func tagger(_ table: [String: [Double]] = [:]) -> EventTagger {
        EventTagger(embedder: StubEmbedder(table: table), useLanguageModel: false)
    }

    func testKeywordMatch() async {
        let tags = await tagger().tag([event("1", "Reading")], goals: [reading, gym], existing: [:])
        XCTAssertEqual(tags["1"]?.goalId, "read")
        XCTAssertEqual(tags["1"]?.source, .keyword)
    }

    func testGeneratedBlockCarriesGoal() async {
        let e = event("1", "[>] Something", notes: "Created by Alignment\nGoal: gym")
        let tags = await tagger().tag([e], goals: [reading, gym], existing: [:])
        XCTAssertEqual(tags["1"]?.goalId, "gym")
        XCTAssertEqual(tags["1"]?.source, .generated)
    }

    func testEmbeddingAcceptsCloseAndRejectsFar() async {
        let t = tagger([
            "exercise": [1, 0], "a book": [0, 1],
            "crossfit": [0.95, 0.1], "dentist": [0.3, 0.3],
        ])
        let tags = await t.tag([event("1", "CrossFit"), event("2", "Standup")], goals: [reading, gym], existing: [:])
        XCTAssertEqual(tags["1"]?.goalId, "gym")
        XCTAssertEqual(tags["1"]?.source, .embedding)
        XCTAssertNil(tags["2"]?.goalId, "no vector for the event means no goal")
    }

    func testUserTagWinsAndCachedTagIsReused() async {
        let first = await tagger().tag([event("1", "Reading")], goals: [reading, gym], existing: [:],
                                       userTags: ["reading": .some("gym")])
        XCTAssertEqual(first["1"]?.goalId, "gym")
        XCTAssertEqual(first["1"]?.source, .user)

        let cached = await tagger().tag([event("2", "Standup")], goals: [reading, gym],
                                        existing: ["x": EventTag(eventId: "x", titleKey: "standup", goalId: "read", confidence: 0.8, source: .model)])
        XCTAssertEqual(cached["2"]?.goalId, "read")
        XCTAssertEqual(cached["2"]?.source, .cache)
    }

    func testTagForDeletedGoalIsRedone() async {
        let stale = EventTag(eventId: "1", titleKey: "reading", goalId: "gone", confidence: 1, source: .model)
        let tags = await tagger().tag([event("1", "Reading")], goals: [reading], existing: ["1": stale])
        XCTAssertEqual(tags["1"]?.goalId, "read")
    }

    func testParseChoice() {
        XCTAssertEqual(EventTagger.parseChoice("2", goals: [reading, gym]), .some("gym"))
        XCTAssertEqual(EventTagger.parseChoice("0", goals: [reading, gym]), .some(nil))
        XCTAssertNil(EventTagger.parseChoice("9", goals: [reading, gym]))
        XCTAssertNil(EventTagger.parseChoice("none", goals: [reading, gym]))
    }
}

final class RoundingTests: XCTestCase {
    private func clock(_ time: String, rounded minutes: Int) -> String {
        let day = DateKey.date(from: "2026-09-21")!
        return DateKey.clock(from: DateKey.rounded(DateKey.dateTime(on: day, clock: time)!, toNearest: minutes))
    }

    func testRoundsToNearestQuarter() {
        XCTAssertEqual(clock("10:07", rounded: 15), "10:00")
        XCTAssertEqual(clock("10:08", rounded: 15), "10:15")
        XCTAssertEqual(clock("10:15", rounded: 15), "10:15")
        XCTAssertEqual(clock("10:53", rounded: 15), "11:00")
    }

    func testSecondsAreDropped() {
        let day = DateKey.date(from: "2026-09-21")!
        let at = DateKey.dateTime(on: day, clock: "10:14")!.addingTimeInterval(59)
        let rounded = DateKey.rounded(at, toNearest: 15)
        XCTAssertEqual(DateKey.clock(from: rounded), "10:15")
        XCTAssertEqual(Calendar.current.component(.second, from: rounded), 0)
    }

    func testStepOfZeroIsLeftAlone() {
        XCTAssertEqual(clock("10:07", rounded: 0), "10:07")
    }
}
