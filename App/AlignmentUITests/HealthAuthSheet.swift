import XCTest

/// The system Health Access sheet. It's a remote view controller, but it
/// surfaces inside the app's own element hierarchy, so it can be driven with
/// the app's XCUIApplication. Identifiers below were read off a live sheet on
/// iOS 18.2; they are Apple's, not ours, so a failure to find one means the
/// sheet changed rather than that the app is broken.
struct HealthAuthSheet {
    let app: XCUIApplication

    var allow: XCUIElement { app.buttons["UIA.Health.AuthSheet.DoneButton"] }
    var dontAllow: XCUIElement { app.buttons["UIA.Health.AuthSheet.CancelButton"] }
    var turnOnAll: XCUIElement { app.cells["UIA.Health.AuthSheet.AllCategoryButton"] }

    /// The four read types the app asks for, by the sheet's own switch cells.
    static let readTypes = ["Sleep", "Steps", "ExerciseMinutes", "HeartRate"]

    /// Address a type through its row, not through the nested switch: after any
    /// tap on the sheet, a `switches[...]` query resolves against a stale
    /// snapshot and returns a neighbouring row's state. The cell itself is
    /// stable, and carries the same on/off value.
    func row(_ type: String) -> XCUIElement {
        app.cells["UIA.Health.Read.\(type).SwitchCell"]
    }

    func isOn(_ type: String) -> Bool {
        row(type).value as? String == "1"
    }

    func turnOn(_ type: String) {
        row(type).switches.firstMatch.tap()
    }

    @discardableResult
    func waitUntilPresented(timeout: TimeInterval = 20) -> Bool {
        allow.waitForExistence(timeout: timeout)
    }

    /// Allow stays disabled until at least one type is switched on, so every
    /// path that ends in Allow has to turn something on first.
    func tapAllowOnceEnabled(_ test: XCTestCase, timeout: TimeInterval = 10) {
        let enabled = NSPredicate(format: "isEnabled == true")
        test.expectation(for: enabled, evaluatedWith: allow)
        test.waitForExpectations(timeout: timeout)
        allow.tap()
    }
}

extension XCTestCase {
    /// Debug builds fall back to sample Health data whenever the source is
    /// disconnected, so any "did the app invent a number" assertion is only
    /// meaningful against Release. The reseed control is Debug-only, which
    /// makes it a reliable in-app marker for which build is running.
    func isReleaseBuild(_ app: XCUIApplication) -> Bool {
        // Returning normally keeps the completed permission journey counted as
        // passed on Debug. Only the Release-only data assertions are omitted.
        !app.buttons["Reseed test goals"].exists
    }
}
