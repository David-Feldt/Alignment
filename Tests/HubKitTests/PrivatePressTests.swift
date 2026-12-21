@testable import AlignmentKit
import Foundation
import XCTest
@testable import HubKit

final class PrivatePressTests: XCTestCase {
    private var directory: URL!
    private var store: HubStore!
    /// 7am on the morning the paper is made.
    private let morning = DateKey.dateTime(on: DateKey.date(from: "2026-12-16")!, clock: "07:00")!
    private let connection = try! PrivatePress.Connection(code: PrivatePressTests.code(url: "https://press.example.com", token: "ppa_secret"))

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try HubStore(directory: directory)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private static func code(url: String, token: String) -> String {
        let json = try! JSONSerialization.data(withJSONObject: ["url": url, "token": token])
        return "ppc_" + json.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Minutes after midnight on the day `offset` days from the morning.
    private func at(_ offset: Int, _ minutes: Double) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: morning))!
            .addingTimeInterval(minutes * 60)
    }

    private let purpose: @Sendable (String) -> ActivityPurpose = { $0 == "com.apple.dt.Xcode" ? .productive : .relax }

    // MARK: - Connection

    func testReadsTheCodeFromPrivatePress() throws {
        XCTAssertEqual(connection.url.absoluteString, "https://press.example.com")
        XCTAssertEqual(connection.token, "ppa_secret")
        XCTAssertEqual(connection.endpoint.absoluteString, "https://press.example.com/api/alignment")
        // Pasted with stray whitespace, as copied text often is.
        XCTAssertNoThrow(try PrivatePress.Connection(code: "  \(Self.code(url: "http://localhost:3000", token: "ppa_x"))\n"))
    }

    func testRefusesCodesThatArentPrivatePresss() {
        XCTAssertThrowsError(try PrivatePress.Connection(code: "hello"))
        XCTAssertThrowsError(try PrivatePress.Connection(code: Self.code(url: "http://press.example.com", token: "ppa_x")))
        XCTAssertThrowsError(try PrivatePress.Connection(code: Self.code(url: "https://press.example.com", token: "secret")))
    }

    // MARK: - Summary

    func testSummarisesLastNightYesterdayAndTheWeeksGoals() throws {
        let health = (-3...0).map { offset in
            HubHealthDay(day: DateKey.string(from: at(offset, 0)), sleepHours: 7 + Double(offset) * 0.25,
                         sleepStart: at(offset, -60), sleepEnd: at(offset, 420))
        }
        let run = Goal(id: "run 1!", title: "Run", goalType: .habit, timesPerPeriod: 3, period: .week, timeCommitmentMinutes: 40)
        let events = [HubEvent(id: "e", title: "Run", start: at(-2, 1080), end: at(-2, 1120), goalId: run.id)]
        _ = try store.apply(HubUpload(goals: [run], focus: "", calendar: HubCalendarWindow(start: at(-10, 0), end: at(5, 0), events: events),
                                      health: health, decisions: [:]))
        // Yesterday: an hour of Xcode on the Mac, half an hour of it on the phone, overlapping by ten minutes.
        try store.save([AppSession(device: .mac, app: "com.apple.dt.Xcode", start: at(-1, 600), end: at(-1, 660))], from: "mac")
        try store.save([AppSession(device: .iphone, app: "com.burbn.instagram", start: at(-1, 650), end: at(-1, 680))], from: "phone")
        // Two days ago: something, so the trend has two days.
        try store.save([AppSession(device: .mac, app: "com.apple.dt.Xcode", start: at(-2, 600), end: at(-2, 620))], from: "mac")

        let digest = try PrivatePress.digest(from: store, now: morning, purpose: purpose)
        XCTAssertEqual(digest.date, "2026-12-16")
        XCTAssertEqual(digest.sleep?.hours, 7)
        XCTAssertNotNil(digest.sleep?.start)
        XCTAssertEqual(digest.sleepHistory.map(\.hours), [6.3, 6.5, 6.8, 7])

        let yesterday = try XCTUnwrap(digest.yesterday)
        XCTAssertEqual(yesterday.date, "2026-12-15")
        XCTAssertEqual(yesterday.minutes, 80)  // the overlap counts once
        XCTAssertEqual(yesterday.macMinutes, 60)
        XCTAssertEqual(yesterday.iphoneMinutes, 30)
        XCTAssertEqual(yesterday.categories.map(\.name), ["Productive", "Relax"])
        XCTAssertEqual(yesterday.topApps.first?.minutes, 60)
        // Days with nothing recorded are left out rather than sent as zero.
        XCTAssertEqual(digest.screenHistory.map(\.date), ["2026-12-14", "2026-12-15"])

        let goal = try XCTUnwrap(digest.goals.first)
        XCTAssertEqual(goal.id, "run1")  // only characters Private Press accepts
        XCTAssertEqual(goal.sessions, 1)
        XCTAssertEqual(goal.minutes, 40)
        XCTAssertEqual(goal.expectedSessions, 3, accuracy: 0.01)
        XCTAssertEqual(goal.expectedMinutes ?? 0, 120, accuracy: 0.5)
    }

    func testSendsNoGoalsBeforeACalendarIsKnownAndNothingForAnEmptyDay() throws {
        let digest = try PrivatePress.digest(from: store, now: morning, purpose: purpose)
        XCTAssertNil(digest.sleep)
        XCTAssertNil(digest.yesterday)
        XCTAssertEqual(digest.goals, [])
        XCTAssertEqual(digest.screenHistory, [])
    }

    // MARK: - Sending

    private final class Server: @unchecked Sendable {
        var requests: [URLRequest] = []
        var status = 200
        var body = Data(#"{"ok":true}"#.utf8)
        var send: PrivatePress.Send {
            { request in
                self.requests.append(request)
                return (self.body, HTTPURLResponse(url: request.url!, statusCode: self.status, httpVersion: nil, headerFields: nil)!)
            }
        }
    }

    func testSendsOnceUntilSomethingChanges() async throws {
        let server = Server()
        try await PrivatePress.sync(into: store, now: morning, purpose: purpose, connection: connection, send: server.send)
        let request = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://press.example.com/api/alignment")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ppa_secret")
        let sent = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
        XCTAssertEqual(sent?["version"] as? Int, 1)
        XCTAssertEqual(sent?["date"] as? String, "2026-12-16")
        XCTAssertNotNil(store.date(.lastPress))

        try await PrivatePress.sync(into: store, now: morning, purpose: purpose, connection: connection, send: server.send)
        XCTAssertEqual(server.requests.count, 1, "nothing changed, so nothing is sent")

        _ = try store.apply(HubUpload(goals: [], focus: "", calendar: nil, health: [HubHealthDay(day: "2026-12-16", sleepHours: 6)], decisions: [:]))
        try await PrivatePress.sync(into: store, now: morning, purpose: purpose, connection: connection, send: server.send)
        XCTAssertEqual(server.requests.count, 2, "last night's sleep arrived")
    }

    func testDoesNothingUntilConnected() async throws {
        let server = Server()
        try await PrivatePress.sync(into: store, now: morning, purpose: purpose, connection: nil, send: server.send)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testAsksForANewCodeWhenTheTokenIsRefusedAndTriesAgainLater() async throws {
        let server = Server()
        server.status = 401
        do {
            try await PrivatePress.sync(into: store, now: morning, purpose: purpose, connection: connection, send: server.send)
            XCTFail("should throw")
        } catch let problem as PrivatePress.Problem {
            XCTAssertTrue(problem.needsCode)
        }
        XCTAssertNotNil(store.value(.pressProblem))

        server.status = 200
        try await PrivatePress.sync(into: store, now: morning, purpose: purpose, connection: connection, send: server.send)
        XCTAssertEqual(server.requests.count, 2, "a failed send isn't remembered as sent")
        XCTAssertNil(store.value(.pressProblem))
    }

    func testShowsTheServersReasonForARefusedSummary() async throws {
        let server = Server()
        server.status = 422
        server.body = Data(#"{"error":"Summary not accepted. version: Invalid input"}"#.utf8)
        do {
            try await PrivatePress.sync(into: store, now: morning, purpose: purpose, connection: connection, send: server.send)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Summary not accepted. version: Invalid input")
        }
    }
}
