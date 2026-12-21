import XCTest

/// The add-block sheet's Start and End pickers must open and change the time.
/// Needs calendar access granted up front (`simctl privacy … grant calendar`),
/// or the Plan tab's add button stays disabled.
final class AddBlockTimeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testStartAndEndTimesCanBePicked() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-has_completed_onboarding", "YES"]
        app.launch()

        app.tabBars.buttons["Plan"].tap()
        let add = app.navigationBars.buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20), "No add button on the Plan tab")
        try XCTSkipUnless(add.isEnabled, "Calendar isn't connected on this simulator")
        add.tap()

        let start = app.datePickers["add-block-start"]
        let end = app.datePickers["add-block-end"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), "Start picker never appeared")
        XCTAssertTrue(end.exists, "End picker never appeared")
        XCTAssertTrue(start.isHittable, "Start picker can't be tapped")

        let startBefore = time(start)
        let endBefore = time(end)

        start.tap()
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 5), "Tapping Start opened no time wheel")
        // Hour wheel: move it one step, whatever the current hour.
        wheel.swipeUp()
        dismissPopover(app)

        XCTAssertNotEqual(time(start), startBefore, "Start didn't change")
        XCTAssertNotEqual(time(end), endBefore, "End didn't follow Start")

        let endAfterStart = time(end)
        end.tap()
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 5), "Tapping End opened no time wheel")
        app.pickerWheels.firstMatch.swipeUp()
        dismissPopover(app)
        XCTAssertNotEqual(time(end), endAfterStart, "End didn't change")
    }

    /// The time the compact picker shows: its button is labelled "Time
    /// Picker" and carries the time as its value.
    private func time(_ picker: XCUIElement) -> String {
        picker.buttons.firstMatch.value as? String ?? ""
    }

    /// The compact picker's popover closes on a tap outside it.
    private func dismissPopover(_ app: XCUIApplication) {
        app.navigationBars["New block"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
}
