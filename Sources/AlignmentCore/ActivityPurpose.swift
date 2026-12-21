import Foundation

public enum ActivityPurpose: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Most purposeful first: the order sets how dark each one is drawn.
    case productive = "Productive", communication = "Communication", browsing = "Browsing"
    case relax = "Relax", other = "Other"
    public var id: String { rawValue }

    public static func suggested(for app: String) -> Self {
        let id = app.lowercased()
        let groups: [(Self, [String])] = [
            (.browsing, ["com.apple.safari", "com.apple.mobilesafari", "com.google.chrome", "org.mozilla.firefox", "company.thebrowser", "com.microsoft.edgemac", "com.brave.browser"]),
            (.communication, ["com.apple.mobilesms", "com.apple.mail", "com.apple.mobilemail", "com.apple.incallservice", "com.apple.facetime", "com.tinyspeck.slack", "com.hnc.discord", "com.burbn.threads", "net.whatsapp", "org.telegram", "us.zoom", "com.microsoft.teams", "com.google.gmail"]),
            (.relax, ["com.spotify", "com.apple.music", "com.apple.tv", "com.apple.podcasts", "com.google.ios.youtube", "com.netflix", "com.burbn.instagram", "com.zhiliaoapp", "com.reddit", "com.atebits.tweetie", "com.valvesoftware.steam", "tv.twitch", "com.amazon.aiv"]),
            (.productive, ["com.apple.dt.xcode", "com.apple.terminal", "com.googlecode.iterm2", "com.microsoft.vscode", "com.todesktop.230313mzl4w4u92", "dev.zed", "com.jetbrains", "com.figma", "com.linear", "notion.id", "com.apple.iwork", "com.microsoft.word", "com.microsoft.excel", "com.microsoft.powerpoint", "com.apple.notes", "com.apple.mobilenotes", "com.apple.ical", "com.apple.mobilecal", "com.apple.reminders", "com.openai", "com.anthropic", "com.rex"]),
        ]
        for (purpose, ids) in groups {
            if ids.contains(where: { id == $0 || id.hasPrefix($0 + ".") }) { return purpose }
        }
        return .other
    }
}
