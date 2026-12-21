import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Turns sentence text into a vector. A protocol so tests can swap in a stub
/// instead of depending on which NaturalLanguage assets the machine has.
public protocol TextEmbedder: Sendable {
    func vector(for text: String) -> [Double]?
}

/// Apple's on-device sentence embedding. Ships with the OS; nothing downloads.
public struct SentenceEmbedder: TextEmbedder {
    public init() {}

    public func vector(for text: String) -> [Double]? {
        NLEmbedding.sentenceEmbedding(for: .english)?.vector(for: text)
    }
}

/// Tags calendar events with the goal they serve, entirely on the phone.
///
/// Cheapest first, and each step only sees what the one before couldn't place:
/// 1. the user's own correction, or a tag already made for this event/title;
/// 2. "[>] " blocks this app wrote, which carry their goal id in the notes;
/// 3. title word overlap with the goal's title;
/// 4. sentence-embedding similarity against each goal's title + description;
/// 5. Apple's on-device model, for whatever is still ambiguous.
/// An event nothing claims is tagged "no goal" so it isn't asked about again.
public struct EventTagger: Sendable {
    public var embedder: TextEmbedder?
    public var useLanguageModel: Bool

    /// Similarity above which an embedding match is trusted outright.
    static let embeddingAccept = 0.72
    /// Below this, the event is treated as unrelated without asking the model.
    static let embeddingFloor = 0.45

    public init(embedder: TextEmbedder? = SentenceEmbedder(), useLanguageModel: Bool = true) {
        self.embedder = embedder
        self.useLanguageModel = useLanguageModel
    }

    /// Tags every event in `events`, reusing `existing` where it still applies.
    /// `userTags` maps a title key to the goal the user picked for it (nil
    /// value = "not a goal"), and wins over everything else.
    public func tag(
        _ events: [CalendarEvent],
        goals: [Goal],
        existing: [String: EventTag],
        userTags: [String: String?] = [:]
    ) async -> [String: EventTag] {
        let goalIds = Set(goals.map(\.id))
        var result: [String: EventTag] = [:]
        var byTitle: [String: EventTag] = [:]
        for tag in existing.values where tag.source != .user {
            byTitle[tag.titleKey] = tag
        }
        var goalVectors: [String: [Double]]?

        for event in events where !event.effectiveAllDay {
            let key = EventTag.titleKey(for: event.isGeneratedBlock ? String(event.title.dropFirst(4)) : event.title)
            func make(_ goalId: String?, _ confidence: Double, _ source: EventTag.Source) -> EventTag {
                EventTag(eventId: event.id, titleKey: key, goalId: goalId, confidence: confidence, source: source)
            }

            if let picked = userTags[key] {
                result[event.id] = make(picked, 1, .user)
                continue
            }
            if let goalId = Self.generatedGoalId(in: event.notes), goalIds.contains(goalId) {
                result[event.id] = make(goalId, 1, .generated)
                continue
            }
            // A cached tag only stands if its goal still exists — a deleted
            // goal's events are re-tagged against what's left.
            if let prior = existing[event.id] ?? byTitle[key], prior.titleKey == key,
               prior.goalId.map(goalIds.contains) ?? true {
                result[event.id] = prior.eventId == event.id ? prior : make(prior.goalId, prior.confidence, .cache)
                continue
            }
            if let goal = goals.first(where: { Self.sharesKeyword(goal: $0.title, event: key) }) {
                let tag = make(goal.id, 0.9, .keyword)
                result[event.id] = tag
                byTitle[key] = tag
                continue
            }

            var best: (goal: Goal, score: Double)?
            if let embedder {
                if goalVectors == nil {
                    goalVectors = Dictionary(uniqueKeysWithValues: goals.compactMap { goal in
                        embedder.vector(for: Self.goalText(goal)).map { (goal.id, $0) }
                    })
                }
                if let eventVector = embedder.vector(for: Self.eventText(event)) {
                    for goal in goals {
                        guard let vector = goalVectors?[goal.id] else { continue }
                        let score = Self.cosine(eventVector, vector)
                        if score > (best?.score ?? -1) { best = (goal, score) }
                    }
                }
            }

            let tag: EventTag
            if let best, best.score >= Self.embeddingAccept {
                tag = make(best.goal.id, best.score, .embedding)
            } else if let best, best.score < Self.embeddingFloor {
                tag = make(nil, 1 - best.score, .embedding)
            } else if useLanguageModel, let answer = await Self.askModel(event: event, goals: goals) {
                tag = make(answer, 0.7, .model)
            } else {
                tag = make(best.map(\.goal.id), best?.score ?? 0, .embedding)
            }
            result[event.id] = tag
            byTitle[key] = tag
        }
        return result
    }

    // MARK: - Helpers

    /// Blocks this app wrote keep `Goal: <id>` in their notes.
    static func generatedGoalId(in notes: String?) -> String? {
        guard let notes, notes.hasPrefix("Created by Alignment") else { return nil }
        return notes.split(whereSeparator: \.isNewline)
            .first { $0.hasPrefix("Goal: ") }
            .map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
    }

    static let stopWords: Set<String> = [
        "every", "each", "daily", "weekly", "week", "day", "days", "times", "more", "less",
        "with", "from", "into", "under", "over", "morning", "afternoon", "evening", "night",
        "hour", "hours", "minutes", "session", "time", "block", "the", "and", "for", "get",
    ]

    /// Goal titles are phrases ("Read every day") and event titles are names
    /// ("Reading"), so whole-title containment rarely fires. Instead, any
    /// content word of four or more letters shared up to a four-letter stem
    /// counts: "read" ~ "reading", "exercise" ~ "exercises".
    static func sharesKeyword(goal: String, event: String) -> Bool {
        func words(_ text: String) -> [String] {
            text.lowercased()
                .split { !$0.isLetter }
                .map(String.init)
                .filter { $0.count >= 4 && !stopWords.contains($0) }
        }
        let goalWords = words(goal)
        return words(event).contains { word in
            goalWords.contains { $0.hasPrefix(word) || word.hasPrefix($0) || $0.prefix(5) == word.prefix(5) && word.count >= 5 }
        }
    }

    static func goalText(_ goal: Goal) -> String {
        [goal.title, goal.description].compactMap { $0 }.joined(separator: ". ")
    }

    static func eventText(_ event: CalendarEvent) -> String {
        let title = event.isGeneratedBlock ? String(event.title.dropFirst(4)) : event.title
        guard let notes = event.notes?.prefix(200), !notes.isEmpty else { return title }
        return "\(title). \(notes)"
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        guard na > 0, nb > 0 else { return 0 }
        return dot / (na.squareRoot() * nb.squareRoot())
    }

    // MARK: - On-device model

    /// Nil when there is no model or it didn't give a usable answer, so the
    /// caller falls back to the embedding's best guess.
    static func askModel(event: CalendarEvent, goals: [Goal]) async -> String?? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), OnDeviceModel.isAvailable {
            let list = goals.enumerated()
                .map { "\($0.offset + 1). \(goalText($0.element))" }
                .joined(separator: "\n")
            let session = LanguageModelSession(instructions: """
            You label calendar events for a goal-tracking app. \
            Given one event and a numbered list of goals, answer with only the number of \
            the goal the event directly works toward, or 0 if it serves none of them.
            """)
            let prompt = "Goals:\n\(list)\n\nEvent: \(eventText(event))"
            guard let response = try? await session.respond(to: prompt, options: GenerationOptions(temperature: 0)) else {
                return nil
            }
            return parseChoice(response.content, goals: goals)
        }
        #endif
        return nil
    }

    /// "2" → the second goal's id; "0" → no goal; anything else → nil (unusable).
    static func parseChoice(_ text: String, goals: [Goal]) -> String?? {
        guard let number = Int(text.filter(\.isNumber).prefix(3)) else { return nil }
        if number == 0 { return .some(nil) }
        guard goals.indices.contains(number - 1) else { return nil }
        return .some(goals[number - 1].id)
    }
}
