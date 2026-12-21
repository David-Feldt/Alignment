import Foundation

/// Which goal a calendar event counts toward, as decided by `EventTagger`.
///
/// Tags are keyed by event id and remember the title they were made from, so
/// an event renamed after it was tagged gets tagged again rather than keeping
/// a stale answer.
public struct EventTag: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// The user said so. Never overwritten by a model.
        case user
        /// A "[>] " block this app wrote, which records its own goal.
        case generated
        /// An earlier tag for the same title.
        case cache
        /// Title words overlap the goal's.
        case keyword
        /// Sentence-embedding similarity.
        case embedding
        /// Apple's on-device language model.
        case model
    }

    public let eventId: String
    public let titleKey: String
    /// Nil means "looked at, belongs to no goal" — still cached, so the event
    /// isn't re-run through the models on every load.
    public let goalId: String?
    public let confidence: Double
    public let source: Source

    public init(eventId: String, titleKey: String, goalId: String?, confidence: Double, source: Source) {
        self.eventId = eventId
        self.titleKey = titleKey
        self.goalId = goalId
        self.confidence = confidence
        self.source = source
    }

    /// Case- and whitespace-insensitive, so "Gym" and "gym " share a cache entry.
    public static func titleKey(for title: String) -> String {
        title.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
