import Network
import XCTest
@testable import AlignmentKit
@testable import HubKit

/// The phone's and Mac's real code, with the real mailbox service between them.
@MainActor
final class MailboxTests: XCTestCase {
    private var directory: URL!
    private var service: Process!
    private var address: URL!
    private var store: HubStore!
    private var phone: StorageService!
    private let key = HubKey()
    private let gym = Goal(id: "g", title: "Gym", goalType: .habit, timesPerPeriod: 3, period: .week)
    /// Nothing listens here, so connecting fails at once.
    private let nowhere = NWEndpoint.hostPort(host: "127.0.0.1", port: 9)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try HubStore(directory: directory.appendingPathComponent("mac"))
        phone = StorageService(defaults: UserDefaults(suiteName: UUID().uuidString)!, directory: directory.appendingPathComponent("phone"))
        phone.initialize()
        try startService()
        phone.hubMailbox = address.absoluteString
    }

    override func tearDown() async throws {
        service.terminate()
        phone.flush()
        try? FileManager.default.removeItem(at: directory)
    }

    private func startService() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../scripts/alignment-mailbox.py").standardized
        service = Process()
        service.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        service.arguments = [script.path, "--port", "0", "--data", directory.appendingPathComponent("box").path]
        let output = Pipe()
        service.standardOutput = output
        try service.run()
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let port = try XCTUnwrap(line.split(separator: ":").last.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        address = try XCTUnwrap(HubMailbox.url(from: "http://127.0.0.1:\(port)"))
    }

    private func phoneSync(to endpoints: [NWEndpoint]? = nil) async throws {
        let storage = phone!
        try await HubExchange(storage: storage, key: key, endpoints: endpoints ?? [nowhere], connectTimeout: endpoints == nil ? 0.3 : 5, makeUpload: {
            HubUpload(
                goals: storage.getGoals(), focus: "", calendar: nil,
                health: [HubHealthDay(day: "2026-03-04", steps: 5000)],
                decisions: storage.hubDecisions, applied: storage.hubApplied
            )
        }).run()
    }

    @discardableResult
    private func macSync() async -> Bool {
        let used = await Mailbox.sync(store, key: key, address: address) { _ in .productive }
        XCTAssertNil(store.value(.mailboxProblem))
        return used
    }

    private func startMac() async throws -> (SyncServer, NWEndpoint) {
        let server = SyncServer(store: store, mailbox: address) { _ in }
        try server.start(key: key, name: "Test \(UUID().uuidString)", port: .any)
        for _ in 0..<100 where (server.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        return (server, .hostPort(host: "127.0.0.1", port: try XCTUnwrap(server.port)))
    }

    func testGoalsEditsAndAppUseCrossWithoutEverMeeting() async throws {
        phone.saveGoal(gym)
        try await phoneSync()
        XCTAssertFalse(phone.hubHasHealthHistory, "the box having it isn't the Mac having it")
        XCTAssertNil(phone.lastHubSync, "nothing has come from the Mac yet")

        let now = Date()
        try store.save([AppSession(device: .mac, app: "a", start: now.addingTimeInterval(-60), end: now)], from: "test")
        let used = await macSync()
        XCTAssertTrue(used)
        XCTAssertEqual(store.goals.map(\.title), ["Gym"])
        XCTAssertEqual(try store.health(day: "2026-03-04")?.steps, 5000)

        var lift = gym
        lift.title = "Lift"
        try store.record(.saveGoal(lift))
        await macSync()
        try await phoneSync()
        XCTAssertEqual(phone.getGoals().map(\.title), ["Lift"])
        XCTAssertTrue(phone.hubHasHealthHistory)
        XCTAssertFalse(phone.hubDays.values.flatMap(\.sessions).isEmpty)

        XCTAssertEqual(store.pendingChanges.count, 1, "repeated until the phone confirms it")
        await macSync()
        XCTAssertEqual(store.pendingChanges.count, 0)
    }

    func testAnAnswerIsKeptUntilTheMacHasReadIt() async throws {
        let proposal = HubProposal(goal: .init(title: "Read"))
        try store.propose(proposal)
        await macSync()
        try await phoneSync()
        XCTAssertEqual(phone.hubProposals.map(\.id), [proposal.id])

        phone.hubDecisions = [proposal.id: true]
        phone.hubProposals = []
        try await phoneSync()
        // The Mac speaks again without having read the answer: a lost upload.
        let stale = try Mailbox.reply(from: store, purpose: { _ in .other }, address: address)
        try await HubMailbox(url: address, key: key).put(stale, in: .mac)
        try await phoneSync()
        XCTAssertEqual(phone.hubDecisions, [proposal.id: true])
        XCTAssertEqual(phone.hubProposals, [], "not offered twice")

        await macSync()
        XCTAssertEqual(try store.proposals().map(\.status), ["accepted"])
        try await phoneSync()
        XCTAssertEqual(phone.hubDecisions, [:])
    }

    func testALateMailboxMessageNeverUndoesADirectSync() async throws {
        phone.saveGoal(gym)
        try await phoneSync()
        let (server, mac) = try await startMac()
        defer { server.stop() }

        var lift = gym
        lift.title = "Lift"
        phone.saveGoal(lift)
        try await phoneSync(to: [mac])
        XCTAssertEqual(store.goals.map(\.title), ["Lift"])
        let used = await macSync()
        XCTAssertFalse(used)
        XCTAssertEqual(store.goals.map(\.title), ["Lift"])
    }

    func testTheMacTellsThePhoneWhereTheMailboxIs() async throws {
        phone.hubMailbox = nil
        do {
            try await phoneSync()
            XCTFail("There was nowhere to sync")
        } catch {}
        let (server, mac) = try await startMac()
        defer { server.stop() }
        try await phoneSync(to: [mac])
        XCTAssertEqual(phone.hubMailbox, address.absoluteString)
    }

    func testAWrongSavedAddressDoesNotStopTheOtherOne() async throws {
        phone.hubMailbox = nil
        let (server, mac) = try await startMac()
        defer { server.stop() }
        // A reserved address that never answers, like a Tailscale one that's gone.
        let began = Date()
        try await phoneSync(to: [.hostPort(host: "192.0.2.1", port: 43187), nowhere, mac])
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
        XCTAssertNotNil(phone.lastHubSync)
    }

    func testTheBoxOnlyHoldsWhatItCannotRead() async throws {
        phone.saveGoal(gym)
        try await phoneSync()
        let box = directory.appendingPathComponent("box")
        let names = try XCTUnwrap(FileManager.default.enumerator(at: box, includingPropertiesForKeys: nil)).allObjects as! [URL]
        let message = try Data(contentsOf: try XCTUnwrap(names.first { $0.lastPathComponent == "phone" }))
        XCTAssertNil(message.range(of: Data("Gym".utf8)))
        XCTAssertThrowsError(try HubCoding.decode(HubUpload.self, from: (message as NSData).decompressed(using: .zlib) as Data))

        // Another pairing key finds nothing, and one side's key can't open the other's.
        let other = try await HubMailbox(url: address, key: HubKey()).get(HubUpload.self, from: .phone)
        XCTAssertNil(other)
        let mailbox = HubMailbox(url: address, key: key)
        let crossed = HubMailbox.Reader(url: mailbox.reader(of: .phone).url, key: mailbox.reader(of: .mac).key)
        do {
            _ = try await crossed.latest(HubUpload.self)
            XCTFail("The widget's key opened the phone's message")
        } catch {}
    }

    func testTheServiceRefusesAnythingElse() async throws {
        let id = String(repeating: "a", count: 64)
        for path in ["", id, "\(id)/other", "../\(id)/mac", "\(id)/mac/x", "\(id.uppercased())/mac"] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: address.absoluteString + "/" + path)))
            request.httpMethod = "PUT"
            request.httpBody = Data([1])
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 404, path)
        }
        XCTAssertNil(HubMailbox.url(from: "http://server.example.ts.net"))
        XCTAssertNotNil(HubMailbox.url(from: "https://server.example.ts.net:8443"))
    }

    func testTheWidgetTakesOnlyNewerMessagesAndStartsANewDay() async throws {
        let noon = DateKey.date(from: "2026-03-04")!.addingTimeInterval(12 * 3600)
        var snapshot = WidgetSnapshot.sample(now: noon)
        let before = snapshot
        let session = HubDayTime.Session(onMac: true, app: "a", purpose: .relax, start: noon, end: noon.addingTimeInterval(60))
        let day = HubDayTime(day: "2026-03-04", sleep: [], sessions: [session])
        XCTAssertFalse(snapshot.update(with: [day], sentAt: noon, now: noon), "the sample synced at 2:15")
        XCTAssertEqual(snapshot, before)

        XCTAssertTrue(snapshot.update(with: [day], sentAt: noon.addingTimeInterval(4 * 3600), now: noon))
        XCTAssertEqual(snapshot.sessions.map(\.purpose), [.relax])
        XCTAssertEqual(snapshot.sleep, before.sleep, "kept when the Mac has none")
        XCTAssertEqual(snapshot.goals, before.goals)

        let tomorrow = noon.addingTimeInterval(24 * 3600)
        XCTAssertTrue(snapshot.update(with: [day], sentAt: tomorrow, now: tomorrow))
        XCTAssertEqual(snapshot.day, "2026-03-05")
        XCTAssertTrue(snapshot.sessions.isEmpty)
    }
}
