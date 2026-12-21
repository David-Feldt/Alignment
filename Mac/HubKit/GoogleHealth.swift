import AlignmentKit
import CryptoKit
import Foundation
import Network
import Security

/// Reads Fitbit's sleep, heart rate and active minutes from the Google Health
/// API, which replaced the Fitbit Web API. Read-only.
public enum GoogleHealth {
    static let api = "https://health.googleapis.com/v4/users/me"
    static let scopes = ["sleep.readonly", "health_metrics_and_measurements.readonly", "activity_and_fitness.readonly"]
        .map { "https://www.googleapis.com/auth/googlehealth." + $0 }

    public struct Problem: LocalizedError {
        public let errorDescription: String?
        /// The sign-in no longer works, so the user has to connect again.
        public var needsSignIn = false
        public init(_ text: String, needsSignIn: Bool = false) {
            errorDescription = text
            self.needsSignIn = needsSignIn
        }
    }

    /// The "Desktop app" OAuth client the user made in Google Cloud, plus the
    /// lasting sign-in. All of it lives in the Keychain.
    public struct Account: Codable, Sendable {
        public var clientId: String
        public var clientSecret: String
        public var refreshToken: String?

        /// Reads the credentials file Google Cloud offers to download.
        public init(credentialsFile data: Data) throws {
            struct File: Decodable {
                struct Client: Decodable { let client_id: String; let client_secret: String }
                let installed: Client?
                let web: Client?
            }
            guard let file = try? JSONDecoder().decode(File.self, from: data) else {
                throw Problem("That isn't a Google credentials file. Download the JSON for your OAuth client in Google Cloud.")
            }
            guard let client = file.installed else {
                throw Problem("That client isn't a Desktop app. In Google Cloud, create an OAuth client of type Desktop app and choose its JSON.")
            }
            clientId = client.client_id
            clientSecret = client.client_secret
        }
    }

    // MARK: - Keychain

    private static let keychain: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: AppIdentity.hub + ".google-health",
        kSecAttrAccount: "account",
    ]

    public static func loadAccount() -> Account? {
        var result: CFTypeRef?
        let request = keychain.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }

    @discardableResult
    public static func save(_ account: Account?) -> Bool {
        SecItemDelete(keychain as CFDictionary)
        guard let account, let data = try? JSONEncoder().encode(account) else { return true }
        let item = keychain.merging([
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    // MARK: - Sign-in

    /// Opens Google's sign-in in the browser, which hands a one-time code back
    /// to a port on this Mac only. Returns the account with its lasting sign-in.
    public static func signIn(_ account: Account, open: @escaping @Sendable (URL) -> Void) async throws -> Account {
        let state = randomText(), verifier = randomText(48)
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let catcher = try await LoopbackCatcher.start(state: state)
        let redirect = "http://127.0.0.1:\(catcher.port)"
        var link = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        link.queryItems = [
            .init(name: "client_id", value: account.clientId), .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"), .init(name: "scope", value: scopes.joined(separator: " ")),
            .init(name: "state", value: state), .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
        ]
        open(link.url!)
        let code = try await catcher.code()

        let tokens = try await Session.token([
            "client_id": account.clientId, "client_secret": account.clientSecret, "code": code,
            "code_verifier": verifier, "grant_type": "authorization_code", "redirect_uri": redirect,
        ])
        guard let refresh = tokens.refresh_token else {
            throw Problem("Google didn't grant lasting access. Try connecting again.")
        }
        var signedIn = account
        signedIn.refreshToken = refresh
        // Fails with a clear message if Fitbit isn't linked to this Google Account.
        _ = try await Session(account: signedIn, accessToken: tokens.access_token).get("/identity")
        return signedIn
    }

    private static func randomText(_ bytes: Int = 24) -> String {
        base64URL(SymmetricKey(size: .init(bitCount: bytes * 8)).withUnsafeBytes { Data($0) })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Fetching

    /// One signed-in connection. Gets a fresh access token when it needs one.
    public final class Session: @unchecked Sendable {
        let account: Account
        private var accessToken: String?

        public init(account: Account, accessToken: String? = nil) {
            self.account = account
            self.accessToken = accessToken
        }

        struct Tokens: Decodable {
            let access_token: String
            let refresh_token: String?
        }

        static func token(_ form: [String: String]) async throws -> Tokens {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var body = URLComponents()
            body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            // `+` survives URLComponents but means a space in a form.
            request.httpBody = Data((body.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 400 || status == 401, String(decoding: data, as: UTF8.self).contains("invalid_grant") {
                throw Problem("The Fitbit sign-in has expired or was removed. Connect Fitbit again.", needsSignIn: true)
            }
            guard status == 200 else { throw Problem("Google refused the Fitbit sign-in (error \(status)).") }
            return try JSONDecoder().decode(Tokens.self, from: data)
        }

        private func token() async throws -> String {
            if let accessToken { return accessToken }
            guard let refresh = account.refreshToken else { throw Problem("Connect Fitbit first.", needsSignIn: true) }
            let token = try await Self.token([
                "client_id": account.clientId, "client_secret": account.clientSecret,
                "refresh_token": refresh, "grant_type": "refresh_token",
            ]).access_token
            accessToken = token
            return token
        }

        func get(_ path: String, query: [String: String] = [:]) async throws -> [String: Any] {
            var url = URLComponents(string: api + path)!
            if !query.isEmpty { url.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
            return try await send(URLRequest(url: url.url!))
        }

        func post(_ path: String, body: [String: Any]) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: api + path)!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            return try await send(request)
        }

        private func send(_ request: URLRequest, retried: Bool = false) async throws -> [String: Any] {
            var request = request
            request.timeoutInterval = 30
            request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, !retried {
                accessToken = nil  // expired after an hour
                return try await send(request, retried: true)
            }
            let text = String(decoding: data, as: UTF8.self)
            if text.contains("ACCOUNT_NOT_LINKED") {
                throw Problem("This Google Account isn't linked to Fitbit. Sign in to the Google Health app with it first.", needsSignIn: true)
            }
            if status == 403 {
                throw Problem("Google won't share that data. Connect Fitbit again and allow all three permissions.", needsSignIn: true)
            }
            guard status == 200 else { throw Problem("Google Health returned error \(status).") }
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }

        /// Sleep sessions that ended on or after `since`, with overlapping
        /// sources already merged by Google.
        public func sleep(since: Date) async throws -> [Night] {
            var nights: [Night] = [], page: String?
            repeat {
                var query = ["filter": "sleep.interval.civil_end_time >= \"\(DateKey.string(from: since))\"", "pageSize": "25"]
                query["pageToken"] = page
                let reply = try await get("/dataTypes/sleep/dataPoints:reconcile", query: query)
                nights += (reply["dataPoints"] as? [[String: Any]] ?? []).compactMap { Night(json: $0["sleep"]) }
                page = (reply["nextPageToken"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            } while page != nil
            return nights
        }

        /// Daily average heart rate and active minutes, in 14-day requests,
        /// the most Google allows for these.
        public func daily(from start: Date, through end: Date) async throws -> [String: (heartRate: Double?, activeMinutes: Int?)] {
            var days: [String: (heartRate: Double?, activeMinutes: Int?)] = [:]
            var from = Calendar.current.startOfDay(for: start)
            let last = Calendar.current.startOfDay(for: end)
            while from <= last {
                let to = min(Calendar.current.date(byAdding: .day, value: 14, to: from)!, Calendar.current.date(byAdding: .day, value: 1, to: last)!)
                for (day, value) in try await rollup("heart-rate", from: from, to: to) {
                    days[day, default: (nil, nil)].heartRate = Self.average(in: value)
                }
                for (day, value) in try await rollup("active-minutes", from: from, to: to) {
                    days[day, default: (nil, nil)].activeMinutes = Self.minutes(in: value)
                }
                from = to
            }
            return days
        }

        private func rollup(_ type: String, from: Date, to: Date) async throws -> [(String, [String: Any])] {
            func civil(_ date: Date) -> [String: Any] {
                let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
                return ["date": ["year": c.year!, "month": c.month!, "day": c.day!], "time": ["hours": 0, "minutes": 0, "seconds": 0]]
            }
            let reply = try await post("/dataTypes/\(type)/dataPoints:dailyRollUp", body: [
                "range": ["start": civil(from), "end": civil(to)], "windowSizeDays": 1,
            ])
            let key = type == "heart-rate" ? "heartRate" : "activeMinutes"
            return (reply["rollupDataPoints"] as? [[String: Any]] ?? []).compactMap { point in
                guard let date = (point["civilStartTime"] as? [String: Any])?["date"] as? [String: Any],
                      let year = Self.number(date["year"]), let month = Self.number(date["month"]), let day = Self.number(date["day"]),
                      let value = point[key] as? [String: Any] else { return nil }
                return (String(format: "%04d-%02d-%02d", Int(year), Int(month), Int(day)), value)
            }
        }

        /// The rollup's average beats per minute, whatever Google calls it.
        static func average(in value: [String: Any]) -> Double? {
            let key = value.keys.sorted().first { $0.lowercased().contains("avg") || $0.lowercased().contains("average") || $0.lowercased().contains("mean") }
            return key.flatMap { number(value[$0]) }.map { ($0 * 10).rounded() / 10 }
        }

        /// Total active minutes across the rollup's activity levels.
        static func minutes(in value: Any?) -> Int? {
            var total: Double?
            func walk(_ value: Any?, key: String) {
                if let object = value as? [String: Any] {
                    for (key, value) in object { walk(value, key: key) }
                } else if let list = value as? [Any] {
                    list.forEach { walk($0, key: key) }
                } else if key.lowercased().contains("minutes"), let number = number(value) {
                    total = (total ?? 0) + number
                }
            }
            walk(value, key: "")
            return total.map { Int($0.rounded()) }
        }

        /// Google writes 64-bit numbers as strings.
        static func number(_ value: Any?) -> Double? {
            (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
        }
    }

    /// One sleep session.
    public struct Night: Hashable, Sendable {
        public var start: Date
        public var end: Date
        public var minutesAsleep: Int
        /// The local time at the end, which decides the day it's filed under.
        public var endOffset: Int

        public init(start: Date, end: Date, minutesAsleep: Int, endOffset: Int) {
            self.start = start
            self.end = end
            self.minutesAsleep = minutesAsleep
            self.endOffset = endOffset
        }

        init?(json: Any?) {
            guard let sleep = json as? [String: Any], let interval = sleep["interval"] as? [String: Any],
                  let start = Self.date(interval["startTime"]), let end = Self.date(interval["endTime"]) else { return nil }
            let summary = sleep["summary"] as? [String: Any]
            self.start = start
            self.end = end
            minutesAsleep = Session.number(summary?["minutesAsleep"]).map { Int($0) } ?? Int(end.timeIntervalSince(start) / 60)
            endOffset = (interval["endUtcOffset"] as? String).flatMap { Int(Double($0.dropLast()) ?? 0) } ?? TimeZone.current.secondsFromGMT(for: end)
        }

        private static func date(_ value: Any?) -> Date? {
            guard let text = value as? String else { return nil }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = text.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
            return formatter.date(from: text)
        }

        /// Like the phone, a night belongs to the day you wake: anything
        /// ending after 6pm counts toward the next day.
        public var day: String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: endOffset) ?? .current
            let wake = calendar.component(.hour, from: end) >= 18 ? calendar.date(byAdding: .day, value: 1, to: end)! : end
            let c = calendar.dateComponents([.year, .month, .day], from: wake)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        }
    }

    /// Reads what's new into the store. The first time it goes back a year
    /// for sleep and three months for the rest; after that, two weeks, to pick
    /// up late syncs and edits. Throws `Problem` when the user must act.
    public static func sync(into store: HubStore, now: Date = Date()) async throws {
        guard let account = loadAccount(), account.refreshToken != nil else { return }
        let session = Session(account: account)
        let backfilled = store.value(.fitbitBackfilled) != nil
        func ago(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: -days, to: now)! }
        do {
            let nights = try await session.sleep(since: ago(backfilled ? 14 : 365))
            let daily = try await session.daily(from: ago(backfilled ? 13 : 97), through: now)
            try store.saveFitbit(sleep: days(from: nights), daily: daily)
            try store.setValue("1", for: .fitbitBackfilled)
            try store.setValue(String(now.timeIntervalSince1970), for: .lastFitbit)
            try store.setValue(nil, for: .fitbitProblem)
        } catch {
            try? store.setValue(error.localizedDescription, for: .fitbitProblem)
            throw error
        }
    }

    /// Adds up each day's sessions, naps included, as the phone does.
    public static func days(from nights: [Night]) -> [HubHealthDay] {
        Dictionary(grouping: nights, by: \.day).map { day, nights in
            let minutes = nights.reduce(0) { $0 + $1.minutesAsleep }
            return HubHealthDay(
                day: day, sleepHours: (Double(minutes) / 6).rounded() / 10,
                sleepStart: nights.map(\.start).min(), sleepEnd: nights.map(\.end).max()
            )
        }.sorted { $0.day < $1.day }
    }
}

/// Waits on 127.0.0.1 for the browser to come back with Google's code.
final class LoopbackCatcher: @unchecked Sendable {
    /// Chosen by the system once the listener is ready.
    var port: UInt16 { listener.port?.rawValue ?? 0 }
    private let listener: NWListener
    private let state: String
    private let lock = NSLock()
    private var waiting: CheckedContinuation<String, Error>?
    private var result: Result<String, Error>?

    private init(listener: NWListener, state: String) {
        self.listener = listener
        self.state = state
    }

    static func start(state: String) async throws -> LoopbackCatcher {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "alignment.google-signin")
        let catcher = LoopbackCatcher(listener: listener, state: state)
        // Must be set before starting, or the listener fails with "Invalid argument".
        listener.newConnectionHandler = { [weak catcher] connection in catcher?.handle(connection, queue: queue) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { update in
                switch update {
                case .ready:
                    listener.stateUpdateHandler = nil  // resume only once
                    continuation.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        return catcher
    }

    /// Gives up after five minutes, like the sign-in page itself.
    func code() async throws -> String {
        defer { listener.cancel() }
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            self?.finish(.failure(GoogleHealth.Problem("Nobody signed in within five minutes. Try connecting again.")))
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(with: result)
            } else {
                waiting = continuation
                lock.unlock()
            }
        }
    }

    private func finish(_ outcome: Result<String, Error>) {
        lock.lock()
        guard result == nil else { return lock.unlock() }
        result = outcome
        let continuation = waiting
        waiting = nil
        lock.unlock()
        continuation?.resume(with: outcome)
    }

    private func handle(_ connection: NWConnection, queue: DispatchQueue) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return connection.cancel() }
            let line = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: "\r\n").first ?? ""
            let parts = line.split(separator: " ")
            let items = parts.count > 1 ? URLComponents(string: String(parts[1]))?.queryItems ?? [] : []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

            var page = "Not found"
            if value("state") == self.state {
                if let code = value("code") {
                    page = "Fitbit is connected. You can close this tab and go back to Alignment Hub."
                    self.finish(.success(code))
                } else if let error = value("error") {
                    page = "Fitbit wasn't connected. You can close this tab."
                    self.finish(.failure(GoogleHealth.Problem(error == "access_denied"
                        ? "Google sign-in was cancelled or blocked." : "Google sign-in failed: \(error).")))
                }
            }
            let reply = "HTTP/1.1 \(page == "Not found" ? "404 Not Found" : "200 OK")\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\n\r\n\(page)"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
