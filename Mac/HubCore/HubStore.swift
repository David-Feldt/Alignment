import AlignmentCore
import Foundation

/// The consolidated record: app sessions from Apple's stores, and what the
/// phone sends. The app and the MCP server each open their own connection.
public final class HubStore: Sendable {
    public enum Key: String {
        case goals, focus, userTags, phone, lastSync, lastCollect, collectProblem, calendarStart, calendarEnd
        /// Set while this Mac's own calendar is the source of events.
        case macCalendar
        case disabledCalendars
        /// When Fitbit was last read, what went wrong if it failed, and whether
        /// its history has been read once.
        case lastFitbit, fitbitProblem, fitbitBackfilled
        /// What was last sent to Private Press (a fingerprint), when, and what went wrong if it failed.
        case pressSent, lastPress, pressProblem
        /// When a read-only copy was last sent to the MCP server, and what went wrong if it failed.
        case lastSnapshot, snapshotProblem
        /// The phone's newest upload and this Mac's newest reply, by `HubSequence`.
        case uploadSequence, replySequence
        /// When the mailbox was last used, and what went wrong if it failed.
        case lastMailbox, mailboxProblem
        /// Only in a read-only copy: when it was taken, and what the Mac knew
        /// that a server can't look up for itself.
        case snapshotTaken, appNames, purposeOverrides, timeZone
    }

    public static var defaultDirectory: URL {
        // For trying the app out on sample data.
        if let path = ProcessInfo.processInfo.environment["ALIGNMENT_HUB_DIR"] { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Alignment Hub", isDirectory: true)
    }

    public let db: Database

    public init(directory: URL = HubStore.defaultDirectory, readOnly: Bool = false) throws {
        if readOnly {
            db = try Database(url: directory.appendingPathComponent("hub.sqlite"), readOnly: true)
            try db.run("PRAGMA query_only = ON")
            return
        }
        // Health and app history in plain SQLite: keep other accounts out.
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        db = try Database(url: directory.appendingPathComponent("hub.sqlite"))
        try db.run("PRAGMA journal_mode = WAL")
        for sql in [
            """
            CREATE TABLE IF NOT EXISTS session (
                source TEXT NOT NULL, device TEXT NOT NULL, app TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL,
                PRIMARY KEY (source, start, app))
            """,
            "CREATE INDEX IF NOT EXISTS session_start ON session (start)",
            """
            CREATE TABLE IF NOT EXISTS event (
                id TEXT NOT NULL, title TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL,
                all_day INTEGER NOT NULL, goal_id TEXT,
                PRIMARY KEY (id, start))
            """,
            """
            CREATE TABLE IF NOT EXISTS health (
                day TEXT PRIMARY KEY, sleep_hours REAL, sleep_start REAL, sleep_end REAL,
                steps INTEGER, active_minutes INTEGER, heart_rate REAL)
            """,
            """
            CREATE TABLE IF NOT EXISTS proposal (
                id TEXT PRIMARY KEY, created REAL NOT NULL, body TEXT NOT NULL, status TEXT NOT NULL)
            """,
            "CREATE TABLE IF NOT EXISTS change (target TEXT PRIMARY KEY, id TEXT NOT NULL, body TEXT NOT NULL)",
            // Read from Fitbit directly. Wins over what the phone's Health sends.
            """
            CREATE TABLE IF NOT EXISTS fitbit (
                day TEXT PRIMARY KEY, sleep_hours REAL, sleep_start REAL, sleep_end REAL,
                active_minutes INTEGER, heart_rate REAL)
            """,
            "CREATE TABLE IF NOT EXISTS setting (key TEXT PRIMARY KEY, value TEXT NOT NULL)",
        ] { try db.run(sql) }
    }

    // MARK: - Settings

    public func value(_ key: Key) -> String? {
        (try? db.run("SELECT value FROM setting WHERE key = ?", [key.rawValue]))?.first?["value"] as? String
    }

    public func date(_ key: Key) -> Date? {
        value(key).flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
    }

    public func setValue(_ value: String?, for key: Key) throws {
        if let value {
            try db.run("INSERT OR REPLACE INTO setting VALUES (?, ?)", [key.rawValue, value])
        } else {
            try db.run("DELETE FROM setting WHERE key = ?", [key.rawValue])
        }
    }

    private func decoded<T: Decodable>(_ key: Key, as type: T.Type = T.self) -> T? {
        value(key).flatMap { try? HubCoding.decode(T.self, from: Data($0.utf8)) }
    }

    private func encoded<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try HubCoding.encode(value), as: UTF8.self)
    }

    // MARK: - A read-only copy

    /// Writes a consistent copy of the whole database to `url`, with what the
    /// Mac knows that another machine can't: app names, the user's app
    /// categories and the time zone. Replaces `url` in one step, so a reader
    /// never sees half a file.
    public func writeSnapshot(to url: URL, appNames: [String: String], purposeOverrides: [String: String], now: Date = Date()) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).partial")
        try? FileManager.default.removeItem(at: temporary)
        try db.run("VACUUM INTO ?", [temporary.path])
        do {
            let copy = try HubStore(database: Database(url: temporary))
            try copy.setValue(String(now.timeIntervalSince1970), for: .snapshotTaken)
            try copy.setValue(encoded(appNames), for: .appNames)
            try copy.setValue(encoded(purposeOverrides), for: .purposeOverrides)
            try copy.setValue(TimeZone.current.identifier, for: .timeZone)
            // Nothing the server needs, and nothing it should hold.
            for key in [Key.pressSent, .pressProblem, .lastSnapshot, .snapshotProblem, .lastMailbox, .mailboxProblem] { try copy.setValue(nil, for: key) }
            try copy.db.run("PRAGMA journal_mode = DELETE")
        }
        // A plain rename: an open reader keeps the file it had, as with rsync.
        guard rename(temporary.path, url.path) == 0 else {
            throw DatabaseError(message: "Couldn't replace \(url.lastPathComponent): \(String(cString: strerror(errno)))")
        }
    }

    private init(database: Database) { db = database }

    /// In a read-only copy, the app names the Mac could see.
    public var snapshotAppNames: [String: String] { decoded(.appNames) ?? [:] }

    /// In a read-only copy, the categories the user chose; nil elsewhere.
    public var snapshotPurposeOverrides: [String: String]? { decoded(.purposeOverrides) }

    // MARK: - What the phone has, plus edits it hasn't picked up yet

    public var goals: [Goal] {
        Goal.inOrder(pendingChanges.reduce(into: decoded(.goals) ?? [Goal]()) { goals, change in
            switch change.action {
            case .saveGoal(let goal):
                if let index = goals.firstIndex(where: { $0.id == goal.id }) { goals[index] = goal } else { goals.append(goal) }
            case .deleteGoal(let id): goals.removeAll { $0.id == id }
            default: break
            }
        })
    }

    public var focus: String {
        pendingChanges.reduce(value(.focus) ?? "") { focus, change in
            if case .setFocus(let text) = change.action { return text }
            return focus
        }
    }

    public var userTags: [String: String?] {
        pendingChanges.reduce(into: decoded(.userTags) ?? [:]) { tags, change in
            if case .tagTitle(let key, let goalId) = change.action { tags[key] = .some(goalId) }
        }
    }

    public var phone: HubPhone? {
        guard var phone: HubPhone = decoded(.phone) else { return nil }
        for change in pendingChanges {
            guard case .setCalendar(let id, let isEnabled) = change.action,
                  let index = phone.calendars.firstIndex(where: { $0.id == id }) else { continue }
            phone.calendars[index].isEnabled = isEnabled
        }
        return phone
    }

    public var pendingChanges: [HubChange] {
        ((try? db.run("SELECT body FROM change ORDER BY rowid")) ?? []).compactMap { row in
            (row["body"] as? String).flatMap { try? HubCoding.decode(HubChange.self, from: Data($0.utf8)) }
        }
    }

    public func record(_ action: HubChange.Action) throws {
        let change = HubChange(action: action)
        try db.run("INSERT OR REPLACE INTO change VALUES (?, ?, ?)", [action.target, change.id, encoded(change)])
    }

    /// Calendars on this Mac the user turned off.
    public var disabledCalendars: [String] { decoded(.disabledCalendars) ?? [] }
    public func setDisabledCalendars(_ ids: [String]) throws { try setValue(encoded(ids), for: .disabledCalendars) }

    // MARK: - App sessions

    /// `replacingSince` clears the source from that point first, because a
    /// late-arriving phone event can change how nearby sessions split.
    public func save(_ sessions: [AppSession], from source: String, replacingSince: Date? = nil) throws {
        try db.transaction {
            if let replacingSince {
                try db.run("DELETE FROM session WHERE source = ? AND start >= ?", [source, replacingSince.timeIntervalSince1970])
            }
            for session in sessions {
                try db.run("INSERT OR REPLACE INTO session VALUES (?, ?, ?, ?, ?)", [
                    source, session.device.rawValue, session.app,
                    session.start.timeIntervalSince1970, session.end.timeIntervalSince1970,
                ])
            }
        }
    }

    /// Sessions touching the range, clipped to it, oldest first.
    public func sessions(in range: DateInterval) throws -> [AppSession] {
        try db.run(
            "SELECT * FROM session WHERE start < ? AND end > ? ORDER BY start",
            [range.end.timeIntervalSince1970, range.start.timeIntervalSince1970]
        ).compactMap { row in
            guard let device = (row["device"] as? String).flatMap(Device.init), let app = row["app"] as? String,
                  let start = row["start"] as? Double, let end = row["end"] as? Double else { return nil }
            return AppSession(
                device: device, app: app,
                start: max(range.start, Date(timeIntervalSince1970: start)),
                end: min(range.end, Date(timeIntervalSince1970: end))
            )
        }
    }

    public func firstSession() -> Date? {
        ((try? db.run("SELECT MIN(start) AS s FROM session"))?.first?["s"] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    // MARK: - From the phone

    /// For an upload straight from the phone, which is always its newest.
    public func apply(_ upload: HubUpload, now: Date = Date()) throws -> HubReply {
        try save(upload, onlyIfNewer: false, now: now)
        return try reply(now: now)
    }

    /// For one from the mailbox, which a direct sync may have overtaken.
    /// Returns whether it was used.
    package func applyIfNewer(_ upload: HubUpload, now: Date = Date()) throws -> Bool {
        try save(upload, onlyIfNewer: true, now: now)
    }

    package func reply(now: Date = Date()) throws -> HubReply {
        // In one transaction, so an upload landing meanwhile can't be
        // acknowledged by a reply that doesn't include it.
        var reply = HubReply(proposals: [])
        try db.transaction {
            reply = HubReply(proposals: try pendingProposals(now: now), changes: pendingChanges)
            let sequence = HubSequence.next(after: value(.replySequence).flatMap(Int.init) ?? 0, now: now)
            try setValue(String(sequence), for: .replySequence)
            reply.sequence = sequence
            reply.acknowledged = value(.uploadSequence).flatMap(Int.init)
            reply.sentAt = now
        }
        return reply
    }

    @discardableResult
    private func save(_ upload: HubUpload, onlyIfNewer: Bool, now: Date) throws -> Bool {
        var isUsed = true
        try db.transaction {
            if onlyIfNewer, (upload.sequence ?? 0) <= value(.uploadSequence).flatMap(Int.init) ?? 0 {
                isUsed = false
                return
            }
            if let sequence = upload.sequence { try setValue(String(sequence), for: .uploadSequence) }
            for id in upload.applied { try db.run("DELETE FROM change WHERE id = ?", [id]) }
            try setValue(encoded(upload.goals), for: .goals)
            try setValue(upload.focus, for: .focus)
            try setValue(encoded(upload.userTags), for: .userTags)
            if let phone = upload.phone { try setValue(encoded(phone), for: .phone) }

            // The same event has a different id on each device, so only one
            // device's calendar is used at a time.
            if let window = upload.calendar, value(.macCalendar) == nil { try replaceEvents(window) }

            // A locked phone reads Health as empty, so a missing number never
            // replaces a known one.
            for day in upload.health where !day.isEmpty {
                try db.run("""
                    INSERT INTO health VALUES (?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (day) DO UPDATE SET
                        sleep_hours = COALESCE(excluded.sleep_hours, sleep_hours),
                        sleep_start = COALESCE(excluded.sleep_start, sleep_start),
                        sleep_end = COALESCE(excluded.sleep_end, sleep_end),
                        steps = COALESCE(excluded.steps, steps),
                        active_minutes = COALESCE(excluded.active_minutes, active_minutes),
                        heart_rate = COALESCE(excluded.heart_rate, heart_rate)
                    """, [
                        day.day, day.sleepHours, day.sleepStart?.timeIntervalSince1970, day.sleepEnd?.timeIntervalSince1970,
                        day.steps, day.activeMinutes, day.heartRateAvg,
                    ])
            }

            for (id, accepted) in upload.decisions {
                try db.run("UPDATE proposal SET status = ? WHERE id = ? AND status = 'pending'", [accepted ? "accepted" : "declined", id])
            }
            try setValue(String(now.timeIntervalSince1970), for: .lastSync)
        }
        return isUsed
    }

    public func saveMacCalendar(_ window: HubCalendarWindow) throws {
        try db.transaction {
            try replaceEvents(window)
            try setValue("1", for: .macCalendar)
        }
    }

    private func replaceEvents(_ window: HubCalendarWindow) throws {
        let start = window.start.timeIntervalSince1970, end = window.end.timeIntervalSince1970
        try db.run("DELETE FROM event WHERE start < ? AND end > ?", [end, start])
        for event in window.events {
            try db.run("INSERT OR REPLACE INTO event VALUES (?, ?, ?, ?, ?, ?)", [
                event.id, event.title, event.start.timeIntervalSince1970, event.end.timeIntervalSince1970,
                event.isAllDay ? 1 : 0, event.goalId,
            ])
        }
        let known = date(.calendarStart)?.timeIntervalSince1970 ?? start
        try setValue(String(min(known, start)), for: .calendarStart)
        try setValue(String(end), for: .calendarEnd)
    }

    public func events(in range: DateInterval) throws -> [HubEvent] {
        try db.run(
            "SELECT * FROM event WHERE start < ? AND end > ? ORDER BY start",
            [range.end.timeIntervalSince1970, range.start.timeIntervalSince1970]
        ).compactMap { row in
            guard let id = row["id"] as? String, let title = row["title"] as? String,
                  let start = row["start"] as? Double, let end = row["end"] as? Double else { return nil }
            return HubEvent(
                id: id, title: title, start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
                isAllDay: row["all_day"] as? Int == 1, goalId: row["goal_id"] as? String
            )
        }
    }

    /// Fitbit's numbers where it has them, otherwise the phone's. A night's
    /// sleep comes whole from one source, so its hours match its times.
    public func health(day: String) throws -> HubHealthDay? {
        func read(_ row: Database.Row?) -> HubHealthDay? {
            row.map { row in
                HubHealthDay(
                    day: day, sleepHours: row["sleep_hours"] as? Double,
                    sleepStart: (row["sleep_start"] as? Double).map(Date.init(timeIntervalSince1970:)),
                    sleepEnd: (row["sleep_end"] as? Double).map(Date.init(timeIntervalSince1970:)),
                    steps: row["steps"] as? Int, activeMinutes: row["active_minutes"] as? Int,
                    heartRateAvg: row["heart_rate"] as? Double
                )
            }
        }
        let phone = read(try db.run("SELECT * FROM health WHERE day = ?", [day]).first)
        guard let fitbit = read(try db.run("SELECT * FROM fitbit WHERE day = ?", [day]).first) else { return phone }
        var merged = phone ?? HubHealthDay(day: day)
        if fitbit.sleepHours != nil {
            merged.sleepHours = fitbit.sleepHours
            merged.sleepStart = fitbit.sleepStart
            merged.sleepEnd = fitbit.sleepEnd
        }
        merged.activeMinutes = fitbit.activeMinutes ?? merged.activeMinutes
        merged.heartRateAvg = fitbit.heartRateAvg ?? merged.heartRateAvg
        return merged
    }

    /// Replaces Fitbit's sleep for each night given. A missing value never
    /// replaces a known one, as with the phone.
    public func saveFitbit(sleep: [HubHealthDay], daily: [String: (heartRate: Double?, activeMinutes: Int?)]) throws {
        try db.transaction {
            for night in sleep {
                try db.run("""
                    INSERT INTO fitbit (day, sleep_hours, sleep_start, sleep_end) VALUES (?, ?, ?, ?)
                    ON CONFLICT (day) DO UPDATE SET
                        sleep_hours = excluded.sleep_hours, sleep_start = excluded.sleep_start, sleep_end = excluded.sleep_end
                    """, [night.day, night.sleepHours, night.sleepStart?.timeIntervalSince1970, night.sleepEnd?.timeIntervalSince1970])
            }
            for (day, value) in daily where value.heartRate != nil || value.activeMinutes != nil {
                try db.run("""
                    INSERT INTO fitbit (day, heart_rate, active_minutes) VALUES (?, ?, ?)
                    ON CONFLICT (day) DO UPDATE SET
                        heart_rate = COALESCE(excluded.heart_rate, heart_rate),
                        active_minutes = COALESCE(excluded.active_minutes, active_minutes)
                    """, [day, value.heartRate, value.activeMinutes])
            }
        }
    }

    /// Forgets everything read from Fitbit, for disconnecting.
    public func clearFitbit() throws {
        try db.run("DELETE FROM fitbit")
        for key in [Key.lastFitbit, .fitbitProblem, .fitbitBackfilled] { try setValue(nil, for: key) }
    }

    // MARK: - Proposals

    public func propose(_ proposal: HubProposal) throws {
        try db.run("INSERT INTO proposal VALUES (?, ?, ?, 'pending')", [
            proposal.id, proposal.createdAt.timeIntervalSince1970,
            String(decoding: HubCoding.encode(proposal), as: UTF8.self),
        ])
    }

    /// Newest first, with their status.
    public func proposals(limit: Int = 50) throws -> [(proposal: HubProposal, status: String)] {
        try db.run("SELECT body, status FROM proposal ORDER BY created DESC LIMIT ?", [limit]).compactMap { row in
            guard let body = row["body"] as? String, let status = row["status"] as? String else { return nil }
            return (try HubCoding.decode(HubProposal.self, from: Data(body.utf8)), status)
        }
    }

    public func answer(_ id: String, accepted: Bool) throws {
        try db.run("UPDATE proposal SET status = ? WHERE id = ?", [accepted ? "accepted" : "declined", id])
    }

    /// A block whose time has passed is dropped rather than offered late.
    public func pendingProposals(now: Date = Date()) throws -> [HubProposal] {
        try db.run("SELECT body FROM proposal WHERE status = 'pending' ORDER BY created").compactMap { row in
            guard let body = row["body"] as? String else { return nil }
            let proposal = try HubCoding.decode(HubProposal.self, from: Data(body.utf8))
            if let block = proposal.block, block.end <= now {
                try db.run("UPDATE proposal SET status = 'expired' WHERE id = ?", [proposal.id])
                return nil
            }
            return proposal
        }
    }
}
