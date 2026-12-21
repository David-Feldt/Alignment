import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A few goal suggestions written for this user by Apple's on-device model,
/// from the goals they already have and what's been on their
/// calendar. They sit above the fixed `GoalSuggestions`, which every user
/// gets and which stay the whole list when there's no model.
///
/// The model only fills in a goal's fields; everything it says is checked
/// here. Unknown categories are dropped, numbers are clamped to what the
/// editor can show, and anything that repeats a goal the user has or a fixed
/// suggestion is dropped too. With nothing to go on — no goals or
/// events — it isn't asked at all, since it could only guess. Nothing leaves
/// the device.
public enum GoalSuggester {
    public struct Context: Sendable {
        public var goals: [Goal]
        /// Titles of recent real events, most frequent first.
        public var eventTitles: [String]

        public init(goals: [Goal], eventTitles: [String]) {
            self.goals = goals
            self.eventTitles = eventTitles
        }

        var isEmpty: Bool {
            goals.isEmpty && eventTitles.isEmpty
        }
    }

    /// What the model returns for one goal, before it's checked.
    struct Idea: Sendable {
        var title: String
        var why: String
        var category: String
        var timesPerWeek: Int
        var minutes: Int
        var timeOfDay: String
    }

    static let maxSuggestions = 4

    public static var isAvailable: Bool { OnDeviceModel.isAvailable }

    /// Nil when there's no model, nothing to go on, or no idea survived.
    public static func suggest(_ context: Context) async -> [Goal]? {
        guard !context.isEmpty else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), isAvailable {
            let session = LanguageModelSession(instructions: instructions)
            guard let response = try? await session.respond(
                to: prompt(context),
                generating: GoalIdeas.self,
                options: GenerationOptions(temperature: 0.4)
            ) else { return nil }
            let ideas = response.content.ideas.map {
                Idea(title: $0.title, why: $0.why, category: $0.category,
                     timesPerWeek: $0.timesPerWeek, minutes: $0.minutes, timeOfDay: $0.timeOfDay)
            }
            let goals = checked(ideas, existing: context.goals)
            return goals.isEmpty ? nil : goals
        }
        #endif
        return nil
    }

    static let instructions = """
    You suggest new goals for a time-planning app. A goal is something the user \
    sets time aside for: a short title, how many times a week, how long each \
    session is, and a time of day. Suggest goals that fit this particular user — \
    what their calendar shows they care about, and \
    what their current goals leave out. Each goal must be a different kind of \
    activity, in a different category where possible. Titles name a concrete \
    activity in two to four plain words, like "Sketch outdoors", "Call \
    grandparents" or "Run 5k" — never a single vague word like "Chat". Don't \
    repeat or reword a goal they already have or one the app already offers. \
    Write the reason to the user, using "you". Be realistic about time.
    """

    static func prompt(_ context: Context) -> String {
        var lines: [String] = []
        if context.goals.isEmpty {
            lines.append("No goals yet.")
        } else {
            lines.append("Current goals:")
            for goal in context.goals.prefix(15) {
                lines.append("- \(goal.title) — \(goal.scheduleLabel.lowercasedFirst)")
            }
        }

        if !context.eventTitles.isEmpty {
            lines.append("On their calendar lately:")
            for title in context.eventTitles.prefix(20) { lines.append("- \(title)") }
        }

        lines.append("Already offered by the app: " + GoalSuggestions.all.map(\.title).joined(separator: ", "))
        lines.append("")
        lines.append("Suggest \(maxSuggestions) new goals for this user.")
        return lines.joined(separator: "\n")
    }

    /// Turns raw ideas into goals the editor and planner can use, dropping
    /// anything malformed or already covered.
    static func checked(_ ideas: [Idea], existing: [Goal]) -> [Goal] {
        let categories = Set(GoalCategory.all.map(\.key))
        var taken = (existing + GoalSuggestions.all).map { normalized($0.title) }
        var result: [Goal] = []

        for idea in ideas {
            let title = idea.title
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            let key = normalized(title)
            guard !key.isEmpty, title.count <= 40, title.split(separator: " ").count <= 5,
                  categories.contains(idea.category),
                  !taken.contains(where: { overlaps($0, key) }) else { continue }
            taken.append(key)

            let times = min(max(idea.timesPerWeek, 1), 7)
            let minutes = min(max(Int((Double(idea.minutes) / 5).rounded()) * 5, 5), 240)
            let why = idea.why.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(Goal(
                title: title.prefix(1).uppercased() + title.dropFirst(),
                description: why.isEmpty ? nil : String((why.prefix(1).uppercased() + why.dropFirst()).prefix(120)),
                goalType: .habit,
                timesPerPeriod: times == 7 ? 1 : times,
                period: times == 7 ? .day : .week,
                timeCommitmentMinutes: minutes,
                preferredTimes: GoalTimeOfDay(rawValue: idea.timeOfDay).map { [$0] } ?? [],
                category: idea.category
            ))
            if result.count == maxSuggestions { break }
        }
        return result
    }

    private static func normalized(_ title: String) -> String {
        title.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
            .split(separator: " ").joined(separator: " ")
    }

    /// "Read" and "Read more" are the same goal; so are equal titles.
    private static func overlaps(_ a: String, _ b: String) -> Bool {
        let wordsA = Set(a.split(separator: " ")), wordsB = Set(b.split(separator: " "))
        return a == b || wordsA.isSubset(of: wordsB) || wordsB.isSubset(of: wordsA)
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
@Generable
struct GoalIdeas {
    @Guide(description: "New goals for this user", .count(GoalSuggester.maxSuggestions))
    var ideas: [GoalIdeaDraft]
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
struct GoalIdeaDraft {
    /// Asked first so the fields follow from it; it becomes the goal's description.
    @Guide(description: "One short sentence to the user, using \"you\", on why this suits them")
    var why: String
    @Guide(description: "Two to four plain words naming a concrete activity, e.g. \"Call grandparents\"")
    var title: String
    @Guide(.anyOf(["life", "social", "activity", "relax", "entertainment", "creative", "learning", "productive"]))
    var category: String
    @Guide(description: "Sessions per week; 7 means every day", .range(1...7))
    var timesPerWeek: Int
    @Guide(description: "Minutes per session", .range(5...180))
    var minutes: Int
    @Guide(.anyOf(["morning", "afternoon", "evening", "night", "any"]))
    var timeOfDay: String
}
#endif
