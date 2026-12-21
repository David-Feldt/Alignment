import Foundation

/// Names shared between the apps and their helpers, all built from
/// `ALIGNMENT_ID` in App/Config.xcconfig, which each Info.plist carries.
public enum AppIdentity {
    public static let base = Bundle.main.object(forInfoDictionaryKey: "AlignmentID") as? String ?? "com.example.alignment"
    /// The Mac app's bundle identifier, also used to name Keychain items.
    public static let hub = base + ".hub"
    /// Where the phone app and its AlignmentMonitor extension share Screen Time.
    public static let appGroup = "group." + base
    /// Must match BGTaskSchedulerPermittedIdentifiers.
    public static let refreshTask = base + ".hubsync"
}
