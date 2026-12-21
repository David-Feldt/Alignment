/// The notes on a block Alignment adds to the calendar. `EventTagger` reads
/// the goal back out of these, on either device.
package enum BlockNotes {
    package static func make(category: String? = nil, goalId: String? = nil) -> String {
        ["Created by Alignment", category.map { "Category: \($0)" }, goalId.map { "Goal: \($0)" }]
            .compactMap { $0 }.joined(separator: "\n")
    }
}
