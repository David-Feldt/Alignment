@testable import AlignmentKit
import XCTest

final class GoalCategoryTests: XCTestCase {
    /// The MCP server checks categories against the core list.
    func testTheCoreListMatchesTheScreens() {
        XCTAssertEqual(GoalCategory.all.map(\.key), Goal.categories)
    }
}
