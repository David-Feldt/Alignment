import SwiftUI

/// Lets a row in a goals list take a goal dropped on it: the dropped goal
/// takes that row's place.
package struct GoalDropTarget: ViewModifier {
    let index: Int
    let goals: [Goal]
    let move: (String, Int) -> Void
    @State private var isTargeted = false

    package func body(content: Content) -> some View {
        content
            .background(isTargeted ? AlignmentTheme.surfaceLight : .clear)
            .dropDestination(for: String.self) { ids, _ in
                // Any text can be dropped here, so check it's a goal.
                guard let id = ids.first, goals.contains(where: { $0.id == id }) else { return false }
                withAnimation { move(id, index) }
                return true
            } isTargeted: { isTargeted = $0 }
    }
}

package extension View {
    func goalDropTarget(at index: Int, in goals: [Goal], move: @escaping (String, Int) -> Void) -> some View {
        modifier(GoalDropTarget(index: index, goals: goals, move: move))
    }
}

/// The same moves without dragging, for a row's context menu.
package struct GoalMoveButtons: View {
    let goal: Goal
    let index: Int
    let count: Int
    let move: (String, Int) -> Void

    package init(goal: Goal, index: Int, count: Int, move: @escaping (String, Int) -> Void) {
        self.goal = goal
        self.index = index
        self.count = count
        self.move = move
    }

    package var body: some View {
        Button("Move up") { withAnimation { move(goal.id, index - 1) } }.disabled(index == 0)
        Button("Move down") { withAnimation { move(goal.id, index + 1) } }.disabled(index >= count - 1)
        Button("Move to top") { withAnimation { move(goal.id, 0) } }.disabled(index == 0)
    }
}

/// Marks a row as movable.
package struct GoalDragHandle: View {
    package init() {}

    package var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11))
            .foregroundStyle(AlignmentTheme.textMuted)
            .frame(width: 24, height: 32)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}
