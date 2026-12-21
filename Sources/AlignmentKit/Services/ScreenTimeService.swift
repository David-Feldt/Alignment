import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if os(iOS)
import DeviceActivity
import FamilyControls
#endif

/// Screen time on iOS goes through Apple's Screen Time API, which never hands
/// the app raw usage. What it does allow: the user picks apps and categories
/// (`FamilyActivitySelection`), we ask `DeviceActivityCenter` to fire events as
/// their combined use crosses thresholds, and the `AlignmentMonitor` extension
/// records the highest threshold reached each day in the shared App Group.
///
/// So the minutes here are a floor ("at least 45m today") for the apps the user
/// chose, not a total for the whole phone. `AppUsageData.isLowerBound` carries
/// that through to the tile and the analysis prompt.
///
/// The App Group keys must match `AlignmentMonitor/DeviceActivityMonitorExtension`.
public final class ScreenTimeService: @unchecked Sendable {
    public static let shared = ScreenTimeService()

    static let appGroup = AppIdentity.appGroup
    static let minutesKey = "screenTime.minutesByDay"
    static let selectionKey = "screenTime.selection"
    static let trackingSinceKey = "screenTime.trackingSince"
    static let eventPrefix = "atLeast."
    /// Last monitoring start and extension callback, for debugging on device.
    static let diagnosticKey = "screenTime.diagnostic"

    /// Minute marks we're told about. Finer early on, where most days sit;
    /// iOS reports each one once per day.
    static let thresholds = [5, 10, 15, 20, 30, 45, 60, 75, 90, 105, 120, 150, 180, 210, 240, 300, 360, 420, 480, 600]

    private let defaults: UserDefaults

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? UserDefaults(suiteName: Self.appGroup) ?? .standard
    }

    /// Development signing allows Family Controls; App Store distribution
    /// needs Apple to approve the team for it. Turning this off means also
    /// disabling the entitlements and the AlignmentMonitor embed.
    static let isEnabled = true

    public var isAvailable: Bool {
        #if os(iOS)
        return Self.isEnabled
        #else
        return false
        #endif
    }

    /// Screen Time access granted by the user.
    public private(set) var isAuthorized = false

    /// Authorized and tracking at least one app or category.
    public var isConnected: Bool { isAuthorized && hasSelection }

    public var statusText: String {
        guard isAvailable else { return "Screen Time isn't available on this device." }
        if !isAuthorized { return "Not connected" }
        if !hasSelection { return "Choose the apps to track" }
        return "Tracking the apps you chose"
    }

    /// Checks authorization, and when `interactive`, asks for it.
    @discardableResult
    public func connect(interactive: Bool = false) async -> Bool {
        guard isAvailable else { return false }
        #if os(iOS)
        let center = AuthorizationCenter.shared
        if center.authorizationStatus != .approved, interactive {
            try? await center.requestAuthorization(for: .individual)
        }
        isAuthorized = await Self.settledStatus(center) == .approved
        // Restarting throws away progress toward the next threshold, so leave a
        // running schedule alone; only a new selection needs a restart.
        if isConnected, !DeviceActivityCenter().activities.contains(.daily) {
            startMonitoring()
        }
        #endif
        return isConnected
    }

    // MARK: - Reading

    public func usage(for date: Date) -> AppUsageData? {
        guard isConnected else {
            #if DEBUG && targetEnvironment(simulator)
            return MockData.appUsage(for: date)
            #else
            return nil
            #endif
        }
        let day = DateKey.string(from: date)
        let byDay = defaults.dictionary(forKey: Self.minutesKey) as? [String: Int] ?? [:]
        let minutes: Int
        if let recorded = byDay[day] {
            minutes = recorded
        } else if let since = defaults.string(forKey: Self.trackingSinceKey), since <= day,
                  day <= DateKey.string(from: Date()) {
            // Tracked that day and never crossed the first threshold.
            minutes = 0
        } else {
            return nil
        }
        return AppUsageData(
            date: date,
            appMinutes: [:],
            totalScreenTimeMinutes: minutes,
            unlockCount: nil,
            isLowerBound: true
        )
    }

    public func openSettings() {
        #if canImport(UIKit) && os(iOS)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        Task { @MainActor in
            UIApplication.shared.open(url)
        }
        #endif
    }

    // MARK: - Selection & monitoring

    #if os(iOS)
    public var selection: FamilyActivitySelection {
        guard let data = defaults.data(forKey: Self.selectionKey),
              let stored = try? PropertyListDecoder().decode(FamilyActivitySelection.self, from: data) else {
            return FamilyActivitySelection()
        }
        return stored
    }

    public func setSelection(_ selection: FamilyActivitySelection) {
        if let data = try? PropertyListEncoder().encode(selection) {
            defaults.set(data, forKey: Self.selectionKey)
        }
        // Today's floor was measured against the old set of apps.
        var byDay = defaults.dictionary(forKey: Self.minutesKey) as? [String: Int] ?? [:]
        byDay[DateKey.string(from: Date())] = nil
        defaults.set(byDay, forKey: Self.minutesKey)

        if isConnected {
            startMonitoring()
        } else {
            DeviceActivityCenter().stopMonitoring()
        }
    }

    /// Just after launch `authorizationStatus` reads `.notDetermined` until
    /// iOS has loaded the real value, so an approved user looks disconnected.
    /// Wait briefly for it to settle rather than trusting the first read.
    private static func settledStatus(_ center: AuthorizationCenter) async -> AuthorizationStatus {
        let deadline = Date().addingTimeInterval(1.5)
        while center.authorizationStatus == .notDetermined, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return center.authorizationStatus
    }

    private var hasSelection: Bool {
        let s = selection
        return !s.applicationTokens.isEmpty || !s.categoryTokens.isEmpty || !s.webDomainTokens.isEmpty
    }

    private func startMonitoring() {
        let s = selection
        let events = Dictionary(uniqueKeysWithValues: Self.thresholds.map { minutes in
            (
                DeviceActivityEvent.Name(Self.eventPrefix + String(minutes)),
                Self.event(for: s, minutes: minutes)
            )
        })
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59, second: 59),
            repeats: true
        )
        let center = DeviceActivityCenter()
        center.stopMonitoring([.daily])
        do {
            try center.startMonitoring(.daily, during: schedule, events: events)
            if defaults.string(forKey: Self.trackingSinceKey) == nil {
                defaults.set(DateKey.string(from: Date()), forKey: Self.trackingSinceKey)
            }
            defaults.set("started \(Date().formatted(date: .omitted, time: .standard))", forKey: Self.diagnosticKey)
        } catch {
            print("[ScreenTime] startMonitoring failed: \(error)")
            defaults.set("start failed: \(error)", forKey: Self.diagnosticKey)
        }
    }

    /// From iOS 17.4 a threshold can count the day's use from the start of the
    /// interval, not just from when monitoring began — so connecting at 11pm
    /// still reports the whole day, and a restart doesn't lose progress.
    private static func event(for s: FamilyActivitySelection, minutes: Int) -> DeviceActivityEvent {
        let threshold = DateComponents(minute: minutes)
        if #available(iOS 17.4, *) {
            return DeviceActivityEvent(
                applications: s.applicationTokens,
                categories: s.categoryTokens,
                webDomains: s.webDomainTokens,
                threshold: threshold,
                includesPastActivity: true
            )
        }
        return DeviceActivityEvent(
            applications: s.applicationTokens,
            categories: s.categoryTokens,
            webDomains: s.webDomainTokens,
            threshold: threshold
        )
    }
    #else
    private var hasSelection: Bool { false }
    #endif
}

#if os(iOS)
extension DeviceActivityName {
    static let daily = Self(AppIdentity.base + ".daily")
}
#endif
