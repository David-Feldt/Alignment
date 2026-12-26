@testable import AlignmentKit
import Network
import XCTest
@testable import HubKit

final class HubKitTests: XCTestCase {
    private var directory: URL!
    private var store: HubStore!
    private let noon = DateKey.dateTime(on: DateKey.date(from: "2026-11-18")!, clock: "12:00")!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try HubStore(directory: directory)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }
    private func session(_ device: Device, _ app: String, _ start: Double, _ end: Double) -> AppSession {
        AppSession(device: device, app: app, start: at(start), end: at(end))
    }
    private func focus(_ app: String, _ minute: Double, _ opening: Bool) -> Biome.FocusEvent {
        .init(time: at(minute), app: app, isOpening: opening)
    }
    private func upload(goals: [Goal] = [], calendar: HubCalendarWindow? = nil, health: [HubHealthDay] = [], decisions: [String: Bool] = [:]) -> HubUpload {
        HubUpload(goals: goals, focus: "Ship", calendar: calendar, health: health, decisions: decisions)
    }
    private var gym: Goal { Goal(id: "g", title: "Gym", goalType: .habit, timesPerPeriod: 7, period: .week, timeCommitmentMinutes: 60) }

    // MARK: - Biome

    /// Builds a file the way Biome does, with a deleted record in the middle.
    private func segb(_ records: [(state: Int32, body: [UInt8])]) -> Data {
        func le(_ value: Int32) -> [UInt8] { withUnsafeBytes(of: value.littleEndian, Array.init) }
        var body: [UInt8] = [], trailer: [UInt8] = []
        for record in records {
            body += [UInt8](repeating: 0, count: 8) + record.body
            trailer = le(Int32(body.count)) + le(record.state) + [UInt8](repeating: 0, count: 8) + trailer
            while body.count % 4 != 0 { body.append(0) }
        }
        let header = Array("SEGB".utf8) + le(Int32(records.count)) + [UInt8](repeating: 0, count: 24)
        return Data(header + body + [UInt8](repeating: 0, count: 64) + trailer)
    }

    private func record(_ app: String, _ time: Date, opening: Bool) -> [UInt8] {
        [0x18, opening ? 1 : 0, 0x21]
            + withUnsafeBytes(of: time.timeIntervalSinceReferenceDate.bitPattern.littleEndian, Array.init)
            + [0x32, UInt8(app.utf8.count)] + Array(app.utf8)
    }

    func testReadsLiveRecordsAndSkipsDeletedOnes() throws {
        let file = segb([(1, record("a.b", at(0), opening: true)), (3, [0xFF, 0xFF, 0xFF]), (1, record("a.b", at(5), opening: false))])
        XCTAssertEqual(try Biome.events(in: file), [focus("a.b", 0, true), focus("a.b", 5, false)])
    }

    func testDamagedFilesThrowInsteadOfCrashing() {
        let good = segb([(1, record("a.b", at(0), opening: true))])
        XCTAssertThrowsError(try Biome.events(in: Data()))
        XCTAssertThrowsError(try Biome.events(in: segb([(1, [0x32, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01])])))
        for length in 0..<good.count { _ = try? Biome.events(in: good.prefix(length)) }
        for index in good.indices {
            var bad = good
            bad[index] = 0xFF
            _ = try? Biome.events(in: bad)
        }
    }

    func testSessionsEndWhenTheNextAppOpensAndSkipTheHomeScreen() {
        let sessions = Biome.sessions(from: [
            focus("orphan", -1, false), focus("a", 0, true), focus("b", 5, true), focus("a", 6, false), focus("b", 9, false),
            focus("com.apple.springboard.today-view", 9, true), focus("com.apple.springboard.today-view", 12, false),
            focus("still.open", 13, true),
        ])
        XCTAssertEqual(sessions, [session(.iphone, "a", 0, 5), session(.iphone, "b", 5, 9)])
    }

    // MARK: - Store and report

    func testReplacingKeepsHistoryAppleHasForgotten() throws {
        try store.save([session(.iphone, "old", 0, 5), session(.iphone, "x", 10, 20)], from: "phone", replacingSince: at(0))
        try store.save([session(.iphone, "x", 10, 12), session(.iphone, "y", 12, 20)], from: "phone", replacingSince: at(8))
        XCTAssertEqual(try store.sessions(in: DateInterval(start: at(0), end: at(60))).map(\.app), ["old", "x", "y"])
    }

    func testUsingBothDevicesAtOnceCountsOnce() throws {
        try store.save([session(.mac, "m", 0, 60)], from: "mac")
        try store.save([session(.iphone, "p", 30, 90)], from: "phone")
        let screen = try Report(store).screen(in: DateInterval(start: at(0), end: at(80)))
        XCTAssertEqual(screen.combined, 80, accuracy: 0.01)
        XCTAssertEqual(screen.mac, 60, accuracy: 0.01)
        XCTAssertEqual(screen.iphone, 50, accuracy: 0.01)
    }

    func testLockedPhoneAndNoCalendarAccessDontEraseData() throws {
        let event = HubEvent(id: "e", title: "Gym", start: at(0), end: at(60), goalId: "g")
        let window = HubCalendarWindow(start: at(-600), end: at(600), events: [event])
        _ = try store.apply(upload(calendar: window, health: [HubHealthDay(day: "2026-11-18", sleepHours: 7.5, steps: 10)]))
        _ = try store.apply(upload(health: [HubHealthDay(day: "2026-11-18", steps: 20)]))
        XCTAssertEqual(try store.health(day: "2026-11-18"), HubHealthDay(day: "2026-11-18", sleepHours: 7.5, steps: 20))
        XCTAssertEqual(try store.events(in: DateInterval(start: at(0), end: at(60))), [event])
        // With access, an empty window means the event was deleted.
        _ = try store.apply(upload(calendar: HubCalendarWindow(start: at(-600), end: at(600), events: [])))
        XCTAssertEqual(try store.events(in: DateInterval(start: at(0), end: at(60))), [])
    }

    func testGoalProgressCountsFinishedBlocksAndWhatWasOnScreen() throws {
        let events = [
            HubEvent(id: "done", title: "Gym", start: at(0), end: at(60), goalId: "g"),
            HubEvent(id: "later", title: "Gym", start: at(300), end: at(360), goalId: "g"),
        ]
        _ = try store.apply(upload(goals: [gym], calendar: HubCalendarWindow(start: at(-700), end: at(700), events: events)))
        try store.save([session(.iphone, "feed", 50, 70)], from: "phone")
        let progress = try XCTUnwrap(Report(store).goals(in: DateKey.dayInterval(for: noon), now: at(120)).first)
        XCTAssertEqual(progress.sessions, 1)
        XCTAssertEqual(progress.minutes, 60, accuracy: 0.01)
        XCTAssertEqual(progress.expectedSessions, 1, accuracy: 0.01)
        XCTAssertEqual(progress.screen.combined, 10, accuracy: 0.01)
    }

    // MARK: - MCP

    private func rpc(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
        let reply = try XCTUnwrap(MCPServer(store: store, now: { self.noon }).handle(data))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    private func tool(_ name: String, _ arguments: [String: Any] = [:]) throws -> (text: String, failed: Bool) {
        let result = try XCTUnwrap(rpc("tools/call", ["name": name, "arguments": arguments])["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        return (content[0]["text"] as? String ?? "", result["isError"] as? Bool ?? false)
    }

    func testHandshakeAndEveryToolWorksOnAnEmptyStore() throws {
        let hello = try XCTUnwrap(rpc("initialize", ["protocolVersion": "2025-06-18"])["result"] as? [String: Any])
        XCTAssertEqual(hello["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNil(MCPServer(store: store).handle(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)))
        XCTAssertNotNil(try rpc("nope")["error"])
        for (name, input) in [
            ("get_status", [:]), ("get_goals", [:]), ("get_day", [:]), ("hourly_summary", [:]), ("summary_14_days", [:]), ("get_sleep", ["start": "2026-11-01"]), ("get_calendar", ["start": "2026-11-01"]), ("usage_by_category", ["start": "2026-11-01"]),
            ("query_range", ["start": "2026-11-01"]), ("top_apps", ["start": "2026-11-18"]),
            ("app_timeline", ["start": "2026-11-18T09:00", "end": "2026-11-18T10:00"]),
        ] as [(String, [String: Any])] {
            let reply = try tool(name, input)
            XCTAssertFalse(reply.failed, "\(name): \(reply.text)")
            XCTAssertNotEqual(reply.text, "{}", name)
        }
        XCTAssertTrue(try tool("compare_goals_to_actual", ["start": "2026-11-01"]).failed)
    }

    func testBadInputIsRefused() throws {
        for (name, input) in [
            ("get_day", ["date": "yesterday"]), ("query_range", ["start": "2020-01-01"]),
            ("propose_block", ["title": "x", "start": "2026-11-18T11:00", "end": "2026-11-18T11:30", "reason": "past"]),
            ("propose_block", ["title": "x", "start": "2026-11-18T14:00Z", "end": "2026-11-18T15:00Z", "reason": "zone"]),
            ("propose_block", ["title": "x", "start": "2026-11-18T14:00", "end": "2026-11-18T15:00", "reason": "r", "goal_id": "no"]),
            ("propose_goal", ["reason": "no title"]), ("propose_goal", ["title": "x", "reason": "r", "category": "no"]),
        ] as [(String, [String: Any])] {
            XCTAssertTrue(try tool(name, input).failed, "\(name) \(input)")
        }
        XCTAssertEqual(try store.proposals().count, 0)
    }

    /// Goals change at once and reach the phone as changes; the calendar is
    /// only ever suggested.
    func testMCPWritesGoalsAndOnlySuggestsBlocks() throws {
        let tools = try XCTUnwrap(rpc("tools/list")["result"] as? [String: Any])["tools"] as! [[String: Any]]
        let writes = tools.filter { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == false }.compactMap { $0["name"] as? String }
        XCTAssertEqual(Set(writes), ["save_goal", "delete_goal", "propose_block"])
        XCTAssertEqual(tools.count, 15)

        let added = try tool("save_goal", ["title": "Read", "times_per_period": 3, "minutes": 30, "preferred_times": ["evening"], "category": "learning"])
        XCTAssertFalse(added.failed, added.text)
        let read = try XCTUnwrap(store.goals.first)
        XCTAssertEqual(read.timesPerPeriod, 3)
        XCTAssertEqual(read.period, .week)
        XCTAssertEqual(read.timeCommitmentMinutes, 30)
        XCTAssertEqual(read.preferredTimes, [.evening])
        XCTAssertEqual(store.pendingChanges.count, 1, "waiting for the phone")

        XCTAssertTrue(try tool("save_goal", ["title": "read"]).failed, "a duplicate title")
        XCTAssertTrue(try tool("save_goal", ["goal_id": "nope", "minutes": 20]).failed)
        XCTAssertTrue(try tool("save_goal", ["goal_id": read.id, "minutes": 2]).failed)
        XCTAssertTrue(try tool("save_goal", ["goal_id": read.id, "category": "made-up"]).failed)
        XCTAssertTrue(try tool("save_goal", ["minutes": 20]).failed, "a new goal needs a title")

        XCTAssertFalse(try tool("save_goal", ["goal_id": read.id, "minutes": 45]).failed)
        XCTAssertEqual(store.goals.first?.timeCommitmentMinutes, 45)
        XCTAssertEqual(store.goals.first?.title, "Read", "fields not given stay")

        let block = ["title": "Read", "start": "2026-11-18T19:00", "end": "2026-11-18T19:30", "goal_id": read.id, "reason": "An empty evening"]
        XCTAssertFalse(try tool("propose_block", block).failed)
        XCTAssertEqual(try store.proposals().first?.proposal.block?.goalId, read.id)
        XCTAssertTrue(try tool("propose_block", block.merging(["start": "2026-11-18T08:00", "end": "2026-11-18T09:00"]) { $1 }).failed, "already over")
        XCTAssertTrue(try tool("propose_block", block.merging(["goal_id": "nope"]) { $1 }).failed)

        XCTAssertFalse(try tool("delete_goal", ["goal_id": read.id]).failed)
        XCTAssertEqual(store.goals, [])
        XCTAssertTrue(try tool("delete_goal", ["goal_id": read.id]).failed)
    }

    func testHourlySummariesUnionOverlapsAndExposeCategories() throws {
        try store.save([session(.mac, "com.apple.dt.Xcode", 0, 30), session(.iphone, "com.spotify.client", 15, 45)], from: "test")
        let response = try MCPServer(store: store, now: { self.at(60) }).call("hourly_summary", ["date": "2026-11-18"]) as! [String: Any]
        let rows = response["hours"] as! [[String: Any]]
        let row = try XCTUnwrap(rows.first { ($0["mac_minutes"] as? Double) == 30 })
        XCTAssertEqual(row["combined_screen_minutes"] as? Double, 45)
        XCTAssertEqual(row["free_minutes"] as? Double, 15)
        let categories = row["categories"] as! [[String: Any]]
        XCTAssertEqual(categories.first { $0["category"] as? String == "Productive" }?["mac_minutes"] as? Double, 30)
        XCTAssertEqual(categories.first { $0["category"] as? String == "Relax" }?["iphone_minutes"] as? Double, 30)
        let fortnight = try MCPServer(store: store).call("summary_14_days", ["end": "2026-11-18"]) as! [String: Any]
        XCTAssertEqual((fortnight["days"] as? [[String: Any]])?.count, 14)
    }

    // MARK: - Sync

    func testHourlySummaryHandlesDaylightSavingTime() throws {
        let original = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "America/Toronto")!
        defer { NSTimeZone.default = original }
        for (date, count) in [("2026-03-08", 23), ("2026-11-01", 25)] {
            let result = try MCPServer(store: store).call("hourly_summary", ["date": date]) as! [String: Any]
            let rows = result["hours"] as! [[String: Any]]
            XCTAssertEqual(rows.count, count)
            XCTAssertEqual(Set(rows.compactMap { $0["start"] as? String }).count, count)
        }
    }

    func testRemoteAddressSelectsDirectConnectionAndRejectsURLs() throws {
        XCTAssertEqual(try HubTransport.endpoint(host: " My-Mac.example.ts.net \n"),
                       .hostPort(host: "my-mac.example.ts.net", port: NWEndpoint.Port(rawValue: HubTransport.syncPort)!))
        XCTAssertEqual(try HubTransport.endpoint(host: "100.64.0.1"),
                       .hostPort(host: "100.64.0.1", port: NWEndpoint.Port(rawValue: HubTransport.syncPort)!))
        XCTAssertEqual(try HubTransport.endpoint(host: " "),
                       .service(name: HubTransport.serviceName, type: HubTransport.serviceType, domain: "local.", interface: nil))
        for bad in ["https://mac", "mac:43187", "mac name", "mac/path", "-mac", "mac..net"] {
            XCTAssertThrowsError(try HubTransport.endpoint(host: bad))
        }
    }

    func testProposalTravelsToThePhoneAndTheAnswerComesBack() async throws {
        try store.propose(HubProposal(createdAt: noon, reason: "You asked", goal: .init(title: "Read", minutes: 30)))
        let key = HubKey()
        let server = SyncServer(store: store) { _ in }
        let name = "Test \(UUID().uuidString)"
        try server.start(key: key, name: name, port: .any)
        defer { server.stop() }
        for _ in 0..<100 where (server.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: try XCTUnwrap(server.port))

        do {
            _ = try await HubTransport.send(upload(), key: HubKey(), to: endpoint, timeout: 3)
            XCTFail("A device with the wrong key got in")
        } catch {}
        XCTAssertNil(store.value(.focus))

        let offered = try await HubTransport.send(upload(goals: [gym]), key: key, to: endpoint).proposals
        XCTAssertEqual(offered.first?.goal?.title, "Read")
        XCTAssertEqual(store.goals.map(\.id), ["g"])

        let id = try XCTUnwrap(offered.first?.id)
        // This time found over Bonjour, the way the phone does it.
        let service = NWEndpoint.service(name: name, type: HubTransport.serviceType, domain: "local.", interface: nil)
        let left = try await HubTransport.send(upload(decisions: [id: true]), key: key, to: service).proposals
        XCTAssertEqual(left, [])
        XCTAssertEqual(try store.proposals().map(\.status), ["accepted"])
    }

    /// The Mac shows an edit at once, the phone makes it once, and nothing the
    /// phone sends before then puts the old value back.
    @MainActor
    func testMacEditsReachThePhoneOnceAndAreNotUndone() throws {
        let phone = StorageService(defaults: UserDefaults(suiteName: UUID().uuidString)!, directory: directory)
        phone.initialize()
        phone.saveGoal(gym)
        func sync() throws -> Bool {
            phone.apply(try store.apply(HubUpload(
                goals: phone.getGoals(), focus: "", calendar: nil, health: [], decisions: [:],
                applied: phone.hubApplied, userTags: phone.getUserTags(),
                phone: HubPhone(calendars: [.init(id: "c", name: "Work", isEnabled: !phone.disabledCalendarIds.contains("c"))], hasCalendar: true, hasHealth: false)
            )).changes)
        }
        XCTAssertFalse(try sync())

        var lift = gym
        lift.title = "Lift"
        try store.record(.saveGoal(gym))
        try store.record(.saveGoal(lift))
        try store.record(.setFocus("Rest"))
        try store.record(.tagTitle(key: "crossfit", goalId: "g"))
        try store.record(.tagTitle(key: "lunch", goalId: nil))
        try store.record(.setCalendar(id: "c", isEnabled: false))
        XCTAssertEqual(store.pendingChanges.count, 5)

        XCTAssertTrue(try sync())
        XCTAssertEqual(store.goals.map(\.title), ["Lift"], "still waiting for the phone to confirm")
        XCTAssertEqual(phone.getGoals().map(\.title), ["Lift"])
        XCTAssertEqual(phone.disabledCalendarIds, ["c"])

        // Edited on the phone before it confirms: the Mac's change isn't repeated.
        lift.title = "Lift heavy"
        phone.saveGoal(lift)
        XCTAssertFalse(try sync())
        XCTAssertEqual(store.pendingChanges, [])
        XCTAssertEqual(store.goals.map(\.title), ["Lift heavy"])
        XCTAssertEqual(store.focus, "", "the phone no longer keeps a focus")
        XCTAssertEqual(store.userTags, ["crossfit": "g", "lunch": nil])
        XCTAssertEqual(store.phone?.calendars.first?.isEnabled, false)

        // An order set on the Mac holds there, on the phone and after it confirms.
        phone.saveGoal(Goal(id: "h", title: "Later", goalType: .habit))
        XCTAssertFalse(try sync())
        XCTAssertEqual(store.goals.map(\.id), ["g", "h"])
        for goal in Goal.moving("h", to: 0, in: store.goals) { try store.record(.saveGoal(goal)) }
        XCTAssertEqual(store.goals.map(\.id), ["h", "g"])
        XCTAssertTrue(try sync())
        XCTAssertEqual(phone.getGoals().map(\.id), ["h", "g"])
        XCTAssertFalse(try sync())
        XCTAssertEqual(store.pendingChanges, [])
        XCTAssertEqual(store.goals.map(\.id), ["h", "g"])
        phone.deleteGoal(id: "h")
        XCTAssertFalse(try sync())

        try store.record(.deleteGoal(id: "g"))
        XCTAssertEqual(store.goals, [])
        XCTAssertTrue(try sync())
        XCTAssertEqual(phone.getGoals(), [])
    }

    func testThisMacsCalendarReplacesThePhonesCopy() throws {
        func window(_ id: String) -> HubCalendarWindow {
            HubCalendarWindow(start: at(-600), end: at(600), events: [HubEvent(id: id, title: "Gym", start: at(0), end: at(60))])
        }
        func ids() throws -> [String] { try store.events(in: DateInterval(start: at(-600), end: at(600))).map(\.id) }
        _ = try store.apply(upload(calendar: window("phone")))
        try store.saveMacCalendar(window("mac"))
        _ = try store.apply(upload(calendar: window("phone")))
        XCTAssertEqual(try ids(), ["mac"])
        try store.setValue(nil, for: .macCalendar)
        _ = try store.apply(upload(calendar: window("phone")))
        XCTAssertEqual(try ids(), ["phone"])
    }

    func testEachMinuteOfADayCountsOnce() throws {
        let event = HubEvent(id: "e", title: "Call", start: at(0), end: at(60))
        _ = try store.apply(upload(
            calendar: HubCalendarWindow(start: at(-700), end: at(700), events: [event]),
            health: [HubHealthDay(day: "2026-11-18", sleepHours: 8, sleepStart: at(-780), sleepEnd: at(-300))]
        ))
        try store.save([session(.mac, "m", 30, 120)], from: "mac")
        try store.save([session(.iphone, "p", 90, 100)], from: "phone")
        let hours = try Report(store).time(on: noon, now: at(180)).hours
        XCTAssertEqual(hours[.sleep] ?? 0, 7, accuracy: 0.01)
        XCTAssertEqual(hours[.calendar] ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(hours[.iphone] ?? 0, 10.0 / 60, accuracy: 0.01)
        XCTAssertEqual(hours[.mac] ?? 0, 50.0 / 60, accuracy: 0.01)
        XCTAssertEqual(hours.values.reduce(0, +), 15, accuracy: 0.01)
        XCTAssertEqual(try Report(store).time(on: at(-3000), now: at(180)).hours, [:])
    }

    /// The phone draws the Mac's day: Fitbit's sleep over its own, both
    /// devices' apps, and the purpose chosen in the Hub, not the suggestion.
    func testThePhoneGetsTheMacsTimingAndPurposes() async throws {
        _ = try store.apply(upload(health: [HubHealthDay(day: "2026-11-18", sleepHours: 7, sleepStart: at(-780), sleepEnd: at(-360))]))
        try store.saveFitbit(sleep: [HubHealthDay(day: "2026-11-18", sleepHours: 8, sleepStart: at(-800), sleepEnd: at(-300))], daily: [:])
        try store.save([session(.mac, "com.apple.dt.Xcode", 30, 120)], from: "mac")
        try store.save([session(.iphone, "com.burbn.instagram", 90, 100)], from: "phone")

        let key = HubKey()
        let server = SyncServer(store: store, purpose: { $0 == "com.burbn.instagram" ? .communication : ActivityPurpose.suggested(for: $0) }) { _ in }
        try server.start(key: key, name: "Test \(UUID().uuidString)", port: .any)
        defer { server.stop() }
        for _ in 0..<100 where (server.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: try XCTUnwrap(server.port))
        let reply = try await HubTransport.send(upload(), key: key, to: endpoint)
        XCTAssertEqual(reply.days?.count, 14)

        let day = try XCTUnwrap(try Report(store).phoneDays(now: at(180), purpose: { ActivityPurpose.suggested(for: $0) }).first)
        XCTAssertEqual(day.day, "2026-11-18")
        XCTAssertEqual(day.sleep.first?.end, at(-300))
        XCTAssertEqual(day.sessions.map(\.onMac), [true, false])
        XCTAssertEqual(day.sessions.map(\.purpose), [.productive, .relax])
        XCTAssertEqual(day.sessions.last?.app, "Instagram")
        XCTAssertEqual(day.macHours, 1.5, accuracy: 0.001)
        XCTAssertEqual(
            try Report(store).phoneDays(1, now: at(180), purpose: { $0 == "com.burbn.instagram" ? .communication : .other }).first?.sessions.last?.purpose,
            .communication
        )

        // A reply from an older Hub, with no days, still decodes.
        let old = try HubCoding.decode(HubReply.self, from: HubCoding.encode(HubReply(proposals: [])))
        XCTAssertNil(old.days)
    }

    func testPairingKeySurvivesCopyPasteAndIsPrivate() throws {
        let key = try SyncServer.key(in: directory)
        XCTAssertEqual(HubKey(text: " \(key.text)\n"), key)
        XCTAssertEqual(try SyncServer.key(in: directory), key)
        XCTAssertNotEqual(try SyncServer.key(in: directory, reset: true), key)
        XCTAssertNil(HubKey(text: "alignment-short"))
        let mode = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent("pairing-key").path)[.posixPermissions]
        XCTAssertEqual(mode as? Int, 0o600)
    }
}
