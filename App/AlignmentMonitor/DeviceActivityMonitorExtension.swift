import DeviceActivity
import Foundation

/// Runs out of process whenever usage of the apps the user picked crosses one
/// of the thresholds `ScreenTimeService` scheduled. iOS never hands us the
/// actual minutes, so each event is a floor: "at least N minutes today".
/// We keep the highest floor reached per day in the shared App Group, where
/// the app reads it back.
///
/// This extension has a tight memory budget, so it deliberately doesn't link
/// AlignmentKit; the keys below must match `ScreenTimeService`.
final class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    private static let appGroup = "group." + (Bundle.main.object(forInfoDictionaryKey: "AlignmentID") as? String ?? "com.example.alignment")
    private static let minutesKey = "screenTime.minutesByDay"
    private static let eventPrefix = "atLeast."
    private static let diagnosticKey = "screenTime.diagnostic"

    override func intervalDidStart(for activity: DeviceActivityName) {
        Self.note("interval started")
    }

    override func eventDidReachThreshold(
        _ event: DeviceActivityEvent.Name,
        activity: DeviceActivityName
    ) {
        guard event.rawValue.hasPrefix(Self.eventPrefix),
              let minutes = Int(event.rawValue.dropFirst(Self.eventPrefix.count)),
              let defaults = UserDefaults(suiteName: Self.appGroup) else { return }
        Self.note("reached \(minutes)m")

        let day = Self.dayKey(Date())
        var byDay = defaults.dictionary(forKey: Self.minutesKey) as? [String: Int] ?? [:]
        // Events can arrive out of order; only ever raise the floor.
        guard minutes > byDay[day, default: 0] else { return }
        byDay[day] = minutes
        defaults.set(byDay, forKey: Self.minutesKey)
    }

    private static func note(_ text: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        UserDefaults(suiteName: appGroup)?.set("\(text) at \(time)", forKey: diagnosticKey)
    }

    private static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
