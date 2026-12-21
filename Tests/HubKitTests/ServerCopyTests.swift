import AlignmentKit
import XCTest
@testable import HubKit

/// The read-only copy a server serves MCP from.
final class ServerCopyTests: XCTestCase {
    private var directory: URL!
    private var store: HubStore!
    private let noon = DateKey.dateTime(on: DateKey.date(from: "2026-11-18")!, clock: "12:00")!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try HubStore(directory: directory)
        let gym = Goal(id: "g", title: "Gym", goalType: .habit, timesPerPeriod: 3, period: .week, timeCommitmentMinutes: 60)
        _ = try store.apply(HubUpload(goals: [gym], focus: "", calendar: nil, health: [], decisions: [:]))
        try store.save([
            AppSession(device: .mac, app: "com.example.writer", start: noon, end: noon.addingTimeInterval(1800)),
        ], from: "mac")
        try store.setValue("fingerprint", for: .pressSent)
    }

    override func tearDown() {
        Report.copiedNames = [:]
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeCopy() throws -> HubStore {
        let folder = directory.appendingPathComponent("copy")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try store.writeSnapshot(
            to: folder.appendingPathComponent("hub.sqlite"),
            appNames: ["com.example.writer": "Writer"], purposeOverrides: ["com.example.writer": "Productive"], now: noon
        )
        return try HubStore(directory: folder, readOnly: true)
    }

    func testTheCopyCarriesWhatTheServerCantLookUp() throws {
        let copy = try makeCopy()
        XCTAssertEqual(copy.goals.map(\.title), ["Gym"])
        XCTAssertEqual(try copy.sessions(in: DateInterval(start: noon, duration: 3600)).count, 1)
        XCTAssertEqual(copy.snapshotAppNames, ["com.example.writer": "Writer"])
        XCTAssertEqual(copy.snapshotPurposeOverrides, ["com.example.writer": "Productive"])
        XCTAssertEqual(copy.value(.timeZone), TimeZone.current.identifier)
        XCTAssertEqual(copy.date(.snapshotTaken), noon)
        XCTAssertNil(copy.value(.pressSent), "nothing about Private Press leaves the Mac")
        XCTAssertNil(store.snapshotPurposeOverrides, "the Mac's own database is unchanged")
        XCTAssertThrowsError(try copy.setValue("x", for: .focus))
    }

    func testWritingAgainReplacesTheCopy() throws {
        XCTAssertEqual(try makeCopy().goals.map(\.title), ["Gym"])
        try store.record(.deleteGoal(id: "g"))
        XCTAssertEqual(try makeCopy().goals, [])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("copy").path)
        XCTAssertEqual(leftovers, ["hub.sqlite"], "no partial file left behind")
    }

    func testReadOnlyServerHidesAndRefusesWriting() throws {
        let server = MCPServer(store: try makeCopy(), readOnly: true, now: { self.noon })
        let reply = try XCTUnwrap(server.handle(Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8)))
        let names = try XCTUnwrap(((JSONSerialization.jsonObject(with: reply) as? [String: Any])?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
            .compactMap { $0["name"] as? String }
        XCTAssertTrue(names.contains("get_day"))
        XCTAssertFalse(names.contains { MCPServer.writingTools.contains($0) })
        XCTAssertThrowsError(try server.call("save_goal", ["title": "Read"]))
        XCTAssertFalse(MCPServer.readOnlyInstructions.contains("save_goal"))
        XCTAssertTrue(MCPServer.readOnlyInstructions.contains("read-only copy"))

        let status = try XCTUnwrap(server.call("get_status", [:]) as? [String: Any])
        XCTAssertNotNil(status["read_only_copy_taken"])
    }

    func testTheCopysNamesAndCategoriesAreUsed() throws {
        let copy = try makeCopy()
        Report.copiedNames = copy.snapshotAppNames
        let server = MCPServer(store: copy, readOnly: true, now: { self.noon })
        let apps = try XCTUnwrap((server.call("top_apps", ["start": "2026-11-18"]) as? [String: Any])?["apps"] as? [[String: Any]])
        XCTAssertEqual(apps.first?["app"] as? String, "Writer")
        XCTAssertEqual(apps.first?["category"] as? String, "Productive")
    }

    /// The whole send, to a local folder rsync treats like a server's.
    func testSendsTheCopyWithRsync() async throws {
        let server = directory.appendingPathComponent("server", isDirectory: true)
        try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
        UserDefaults.standard.set(server.path + "/", forKey: "server_copy_destination")
        defer { UserDefaults.standard.removeObject(forKey: "server_copy_destination") }

        await ServerCopy.send(store, purposeOverrides: ["com.example.writer": "Relax"])
        XCTAssertNil(store.value(.snapshotProblem))
        XCTAssertNotNil(store.date(.lastSnapshot))
        let copy = try HubStore(directory: server, readOnly: true)
        XCTAssertEqual(copy.goals.map(\.title), ["Gym"])
        XCTAssertEqual(copy.snapshotPurposeOverrides, ["com.example.writer": "Relax"])

        UserDefaults.standard.set("nobody@alignment-test.invalid:copy/", forKey: "server_copy_destination")
        await ServerCopy.send(store, purposeOverrides: [:])
        XCTAssertNotNil(store.value(.snapshotProblem), "a failed send is reported, not hidden")
    }
}
