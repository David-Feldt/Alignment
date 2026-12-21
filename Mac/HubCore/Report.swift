import AlignmentCore
import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// A readable guess for phone apps this Mac can't name, such as "Instagram" for
/// com.burbn.instagram. Display only: assistants get the exact id.
public func displayName(_ app: String) -> String {
    let name = Report.name(app)
    guard name == app, app.contains(".") else { return name }
    let generic: Set = ["ios", "iphone", "app", "mobile", "prod", "production", "release", "client", "main"]
    let parts = app.split(separator: ".").dropFirst().map(String.init)
    guard let part = parts.last(where: { !generic.contains($0.lowercased()) }) else { return app }
    return part.prefix(1).uppercased() + part.dropFirst()
}

public extension ActivityPurpose {
    /// What the user picked in the Hub's app list, or the suggestion.
    package static func chosen(for app: String, in defaults: UserDefaults?) -> Self {
        chosen(for: app, overrides: defaults?.dictionary(forKey: "app_purpose_overrides") as? [String: String] ?? [:])
    }

    package static func chosen(for app: String, overrides: [String: String]) -> Self {
        overrides[app].flatMap(Self.init(rawValue:)) ?? suggested(for: app)
    }
}

/// Questions asked of the store, shared by the app and the MCP server.
public struct Report {
    public struct AppTotal: Identifiable, Sendable {
        public let device: Device
        public let app: String
        public let minutes: Double
        public var id: String { device.rawValue + app }
    }

    public struct Screen: Sendable {
        /// Either device in use. Using both at once counts once.
        public let combined: Double
        public let mac: Double
        public let iphone: Double
        public let apps: [AppTotal]
    }

    public struct GoalProgress {
        public let goal: Goal
        public let sessions: Int
        public let minutes: Double
        public let expectedSessions: Double
        /// What was on screen during the goal's calendar blocks.
        public let screen: Screen
    }

    package let store: HubStore
    public init(_ store: HubStore) { self.store = store }

    public static func days(from start: Date, through end: Date) -> [Date] {
        var days: [Date] = []
        var day = Calendar.current.startOfDay(for: start)
        while day <= end, let next = Calendar.current.date(byAdding: .day, value: 1, to: day) {
            days.append(day)
            day = next
        }
        return days
    }

    public func screen(in range: DateInterval) throws -> Screen {
        Self.screen(try store.sessions(in: range))
    }

    package static func screen(_ sessions: [AppSession]) -> Screen {
        func minutes(_ sessions: [AppSession]) -> Double {
            union(sessions.map(\.interval)).reduce(0.0) { $0 + $1.duration } / 60
        }
        struct Key: Hashable { let device: Device, app: String }
        let grouped = Dictionary(grouping: sessions) { Key(device: $0.device, app: $0.app) }
        var apps: [AppTotal] = grouped.map { key, sessions in
            AppTotal(device: key.device, app: key.app, minutes: minutes(sessions))
        }
        apps.sort { $0.minutes == $1.minutes ? $0.id < $1.id : $0.minutes > $1.minutes }
        return Screen(
            combined: minutes(sessions),
            mac: minutes(sessions.filter { $0.device == .mac }),
            iphone: minutes(sessions.filter { $0.device == .iphone }),
            apps: apps
        )
    }

    /// Merged and sorted, so overlapping time isn't counted twice.
    package static func union(_ intervals: [DateInterval]) -> [DateInterval] {
        intervals.sorted { $0.start < $1.start }.reduce(into: []) { merged, next in
            if let last = merged.last, next.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, next.end))
            } else {
                merged.append(next)
            }
        }
    }

    /// Calendar blocks tagged with each goal that have already finished,
    /// against what the goal asks for over the days actually elapsed.
    public func goals(in range: DateInterval, now: Date = Date()) throws -> [GoalProgress] {
        let end = min(range.end, now)
        guard end > range.start else { return [] }
        let elapsed = DateInterval(start: range.start, end: end)
        let events = try store.events(in: elapsed).filter { !$0.isAllDay && $0.start >= elapsed.start && $0.end <= end }
        let sessions = try store.sessions(in: elapsed)
        let weeks = Double(Self.days(from: range.start, through: end.addingTimeInterval(-1)).count) / 7

        return store.goals.map { goal in
            let blocks = events.filter { $0.goalId == goal.id }
            let merged = Self.union(blocks.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
            return GoalProgress(
                goal: goal,
                sessions: blocks.count,
                minutes: merged.reduce(0) { $0 + $1.duration } / 60,
                expectedSessions: Double(goal.timesPerWeek) * weeks,
                screen: Self.screen(Self.clip(sessions, to: merged))
            )
        }
    }

    package static func clip(_ sessions: [AppSession], to blocks: [DateInterval]) -> [AppSession] {
        blocks.flatMap { block in
            sessions.compactMap { session in
                guard let part = session.interval.intersection(with: block), part.duration > 0 else { return nil }
                return AppSession(device: session.device, app: session.app, start: part.start, end: part.end)
            }
        }
    }

    /// Names come from this Mac only. Looking phone apps up online would mean
    /// telling someone which apps are installed, so those keep their id.
    public static func name(_ app: String) -> String {
        let known = [
            "com.apple.MobileSMS": "Messages", "com.apple.InCallService": "Calls", "com.apple.mobilesafari": "Safari",
            "com.apple.mobilemail": "Mail", "com.apple.mobilenotes": "Notes", "com.apple.mobileslideshow": "Photos",
            "com.apple.Preferences": "Settings", "com.apple.mobiletimer": "Clock", "com.apple.camera": "Camera",
            "com.apple.mobilecal": "Calendar",
        ]
        if let name = known[app] ?? copiedNames[app] { return name }
        #if canImport(AppKit)
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return app }
        return url.deletingPathExtension().lastPathComponent
        #else
        return app
        #endif
    }

    /// Names a read-only copy brought from the Mac, for a machine that can't look them up.
    public static var copiedNames: [String: String] = [:]
}
