import AlignmentKit
import CryptoKit
import Foundation
import Security

/// Sends Private Press, the user's morning newspaper, a summary of their
/// rhythm: last night's sleep, yesterday's screen time and the week's goals.
/// The paper is made on a server that can't reach this Mac, so the Hub sends.
/// Only daily totals and app names leave the Mac; never sessions, window
/// titles or calendar events.
public enum PrivatePress {
    public struct Problem: LocalizedError {
        public let errorDescription: String?
        /// The connection no longer works, so the user has to paste a new code.
        public var needsCode = false
        public init(_ text: String, needsCode: Bool = false) {
            errorDescription = text
            self.needsCode = needsCode
        }
    }

    /// Where to send and the upload token, from the code Private Press shows in
    /// its Settings. Kept in the Keychain.
    public struct Connection: Codable, Equatable, Sendable {
        public var url: URL
        public var token: String

        /// Reads "ppc_" followed by base64url JSON: {"url": …, "token": "ppa_…"}.
        public init(code: String) throws {
            let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
            struct Payload: Decodable { let url: String; let token: String }
            var base64 = String(text.dropFirst(4)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            guard text.hasPrefix("ppc_"), let data = Data(base64Encoded: base64),
                  let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
                throw Problem("That isn't a Private Press code. In Private Press, open Settings → Alignment Hub and copy the code.")
            }
            guard let url = URL(string: payload.url), let host = url.host(),
                  url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)) else {
                throw Problem("The code names a server that isn't HTTPS.")
            }
            guard payload.token.hasPrefix("ppa_") else { throw Problem("The code has no upload token. Make a new one in Private Press.") }
            self.url = url
            token = payload.token
        }

        var endpoint: URL { url.appending(path: "api/alignment") }
    }

    // MARK: - Keychain

    private static let keychain: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: AppIdentity.hub + ".private-press",
        kSecAttrAccount: "connection",
    ]

    public static func loadConnection() -> Connection? {
        var result: CFTypeRef?
        let request = keychain.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Connection.self, from: data)
    }

    @discardableResult
    public static func save(_ connection: Connection?) -> Bool {
        SecItemDelete(keychain as CFDictionary)
        guard let connection, let data = try? JSONEncoder().encode(connection) else { return true }
        let item = keychain.merging([
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    // MARK: - The summary

    /// What Private Press accepts at version 1. Field names are its own.
    public struct Digest: Codable, Equatable, Sendable {
        public struct Sleep: Codable, Equatable, Sendable { public var hours: Double; public var start: String?; public var end: String? }
        public struct Night: Codable, Equatable, Sendable { public var date: String; public var hours: Double }
        public struct Named: Codable, Equatable, Sendable { public var name: String; public var minutes: Double }
        public struct Day: Codable, Equatable, Sendable {
            public var date: String
            public var minutes: Double
            public var macMinutes: Double
            public var iphoneMinutes: Double
            public var categories: [Named]
            public var topApps: [Named]
        }
        public struct Total: Codable, Equatable, Sendable { public var date: String; public var minutes: Double }
        public struct GoalWeek: Codable, Equatable, Sendable {
            public var id: String
            public var title: String
            public var target: String
            public var sessions: Int
            public var expectedSessions: Double
            public var minutes: Double
            public var expectedMinutes: Double?
        }

        public var version = 1
        /// The morning it's for: today.
        public var date: String
        public var sleep: Sleep?
        public var sleepHistory: [Night]
        public var yesterday: Day?
        public var screenHistory: [Total]
        public var goals: [GoalWeek]
    }

    /// Today's summary from the store. `purpose` files each app as the user did in the Hub.
    public static func digest(from store: HubStore, now: Date = Date(), purpose: (String) -> ActivityPurpose) throws -> Digest {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        let iso = ISO8601DateFormatter()
        func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        func clip(_ text: String, _ length: Int = 80) -> String { String(text.trimmingCharacters(in: .whitespaces).prefix(length)) }

        // Sleep, filed under the day you woke, so today's is last night's.
        let todayKey = DateKey.string(from: today)
        let lastNight = try store.health(day: todayKey)
        let sleep = lastNight?.sleepHours.map {
            Digest.Sleep(hours: round1($0), start: lastNight?.sleepStart.map(iso.string), end: lastNight?.sleepEnd.map(iso.string))
        }
        let sleepHistory = try (-13...0).compactMap { offset -> Digest.Night? in
            let key = DateKey.string(from: day(offset))
            return try store.health(day: key)?.sleepHours.map { Digest.Night(date: key, hours: round1($0)) }
        }

        // Screen time. A day with nothing recorded is left out, not sent as zero:
        // it means the Hub wasn't collecting, not that the screens were off.
        let report = Report(store)
        func interval(_ offset: Int) -> DateInterval { DateInterval(start: day(offset), end: day(offset + 1)) }
        let screenHistory = try (-14 ... -1).compactMap { offset -> Digest.Total? in
            let sessions = try store.sessions(in: interval(offset))
            guard !sessions.isEmpty else { return nil }
            return Digest.Total(date: DateKey.string(from: day(offset)), minutes: round1(Report.screen(sessions).combined))
        }
        var yesterday: Digest.Day?
        let sessions = try store.sessions(in: interval(-1))
        if !sessions.isEmpty {
            let screen = Report.screen(sessions)
            let byPurpose = Dictionary(grouping: sessions) { purpose($0.app) }
            let categories = ActivityPurpose.allCases.compactMap { category -> Digest.Named? in
                guard let selected = byPurpose[category] else { return nil }
                return Digest.Named(name: category.rawValue, minutes: round1(Report.screen(selected).combined))
            }
            // The same app on both devices is one app here.
            var perApp: [String: Double] = [:]
            for total in screen.apps { perApp[total.app, default: 0] += total.minutes }
            let apps: [(app: String, minutes: Double)] = perApp
                .map { (app: $0.key, minutes: min(24 * 60, $0.value)) }
                .sorted { $0.minutes == $1.minutes ? $0.app < $1.app : $0.minutes > $1.minutes }
            yesterday = Digest.Day(
                date: DateKey.string(from: day(-1)), minutes: round1(screen.combined),
                macMinutes: round1(screen.mac), iphoneMinutes: round1(screen.iphone), categories: categories,
                topApps: apps.prefix(5).map { Digest.Named(name: clip(displayName($0.app)), minutes: round1($0.minutes)) }
            )
        }

        // Goals over the last seven days, as on the Hub's Goals page. Only
        // once a calendar is known; before that every goal would read as missed.
        var goals: [Digest.GoalWeek] = []
        if let since = store.date(.calendarStart) {
            let range = DateInterval(start: max(day(-6), since), end: max(now, since))
            goals = try report.goals(in: range, now: now).prefix(20).map { progress in
                Digest.GoalWeek(
                    id: String(progress.goal.id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.prefix(64)),
                    title: clip(progress.goal.title), target: clip(progress.goal.scheduleLabel),
                    sessions: progress.sessions, expectedSessions: round1(progress.expectedSessions),
                    minutes: round1(progress.minutes),
                    expectedMinutes: progress.goal.timeCommitmentMinutes.map { round1(Double($0) * progress.expectedSessions) }
                )
            }.filter { !$0.id.isEmpty && !$0.title.isEmpty }
        }

        return Digest(
            date: todayKey, sleep: sleep, sleepHistory: sleepHistory, yesterday: yesterday,
            screenHistory: screenHistory, goals: goals
        )
    }

    // MARK: - Sending

    public typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Sends today's summary when it differs from the last one sent, such as
    /// after midnight or once last night's sleep arrives. Does nothing until
    /// connected. Throws `Problem` when the user must act.
    public static func sync(
        into store: HubStore, now: Date = Date(), purpose: @Sendable (String) -> ActivityPurpose,
        connection: Connection? = loadConnection(),
        send: Send = { try await URLSession.shared.data(for: $0) }
    ) async throws {
        guard let connection else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let body = try encoder.encode(try digest(from: store, now: now, purpose: purpose))
            let fingerprint = SHA256.hash(data: body + Data(connection.token.utf8)).map { String(format: "%02x", $0) }.joined()
            guard store.value(.pressSent) != fingerprint else { return }

            var request = URLRequest(url: connection.endpoint, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(connection.token)", forHTTPHeaderField: "Authorization")
            request.httpBody = body
            let (data, response) = try await send(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let reason = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            switch status {
            case 200: break
            case 401: throw Problem("Private Press no longer accepts this Hub. Make a new code in its Settings and paste it here.", needsCode: true)
            case 404: throw Problem("That Private Press server doesn't take Alignment Hub summaries yet.")
            default: throw Problem(reason ?? "Private Press returned error \(status).")
            }
            try store.setValue(fingerprint, for: .pressSent)
            try store.setValue(String(now.timeIntervalSince1970), for: .lastPress)
            try store.setValue(nil, for: .pressProblem)
        } catch let error as URLError {
            // Offline or asleep: say so, and try again on the next sync.
            try? store.setValue("Couldn't reach Private Press (\(error.localizedDescription)).", for: .pressProblem)
            throw error
        } catch {
            try? store.setValue(error.localizedDescription, for: .pressProblem)
            throw error
        }
    }

    /// Forgets the connection and what was sent, for disconnecting.
    public static func disconnect(_ store: HubStore) throws {
        save(nil)
        for key in [HubStore.Key.pressSent, .lastPress, .pressProblem] { try store.setValue(nil, for: key) }
    }
}
