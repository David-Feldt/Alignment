import XCTest

/// HealthKit can't be exercised from a unit test, so the permission behaviour
/// is verified here.
///
/// Every case needs a specific starting authorization state, and HealthKit
/// authorization survives app uninstall — only `simctl erase` clears it. So
/// each test is one ordered journey rather than several small methods, and the
/// three journeys must not share a simulator run. `scripts/health-permissions.sh`
/// erases between them; running the class in one pass will skip the later two.
final class HealthConnectionUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// SRC-01, SRC-03, SRC-04: launch prompts nothing, granting everything
    /// connects the source, and the grant survives a relaunch.
    func testGrantingHealthAccessConnectsTheSource() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-has_completed_onboarding", "YES"]
        app.launch()

        let sheet = HealthAuthSheet(app: app)
        XCTAssertFalse(
            sheet.allow.waitForExistence(timeout: 3),
            "Launch must not raise the Health sheet on its own"
        )

        app.tabBars.buttons["Settings"].tap()

        let status = app.staticTexts["status-health"]
        // First launch backfills 90 days of history before the UI settles, and
        // this test runs on a just-erased simulator by necessity, so the first
        // wait has to tolerate a cold start.
        XCTAssertTrue(status.waitForExistence(timeout: 45), "Health row never appeared")
        try skipUnlessUnauthorized(status)

        app.buttons["connect-health"].tap()

        XCTAssertTrue(sheet.waitUntilPresented(), "Health Access sheet never appeared")
        XCTAssertTrue(sheet.turnOnAll.waitForExistence(timeout: 5), "No 'Turn On All' row on the sheet")
        sheet.turnOnAll.tap()
        sheet.tapAllowOnceEnabled(self)

        // The row re-renders once the request resolves.
        let connected = NSPredicate(format: "label != %@", "Not connected")
        expectation(for: connected, evaluatedWith: app.staticTexts["status-health"])
        waitForExpectations(timeout: 15)

        XCTAssertEqual(app.staticTexts["status-health"].label, "Uses the data you allow in Health")
        XCTAssertFalse(
            app.buttons["connect-health"].exists,
            "Connect should disappear once the source is connected"
        )

        // SRC-04: a granted source stays granted across launches, silently.
        app.terminate()
        app.launch()
        XCTAssertFalse(
            sheet.allow.waitForExistence(timeout: 3),
            "Relaunch must not re-prompt for a permission already granted"
        )
        // A semantic tap occasionally uses a stale accessibility snapshot
        // after relaunch and leaves Review selected. Target the fresh tab's
        // center and verify navigation before asserting permission state.
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10))
        let hittable = NSPredicate(format: "hittable == true")
        expectation(for: hittable, evaluatedWith: settingsTab)
        waitForExpectations(timeout: 10)
        settingsTab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: settingsTab)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(status.waitForExistence(timeout: 30))
        XCTAssertEqual(status.label, "Uses the data you allow in Health", "Connection did not survive relaunch")

        // SRC-05: the simulator's Health store is empty, so a connected source
        // with no samples must read as missing rather than as a measurement.
        guard isReleaseBuild(app) else { return }
        app.tabBars.buttons["Review"].tap()
        let sleep = app.staticTexts["tile-sleep-hours"]
        XCTAssertTrue(sleep.waitForExistence(timeout: 20), "Sleep tile never appeared")
        XCTAssertEqual(sleep.label, "—", "Connected with no samples must not show a number")
        XCTAssertFalse(
            app.staticTexts["tile-sleep-steps"].exists,
            "No step samples exist, so no step count should be rendered"
        )
    }

    /// SRC-02, SRC-04: refusing the sheet must not present itself as a working
    /// connection, and must not leave the app in a state that re-prompts.
    func testDenyingHealthAccessDoesNotReportConnected() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-has_completed_onboarding", "YES"]
        app.launch()
        app.tabBars.buttons["Settings"].tap()

        let status = app.staticTexts["status-health"]
        XCTAssertTrue(status.waitForExistence(timeout: 45), "Health row never appeared")
        try skipUnlessUnauthorized(status)

        app.buttons["connect-health"].tap()

        let sheet = HealthAuthSheet(app: app)
        XCTAssertTrue(sheet.waitUntilPresented(), "Health Access sheet never appeared")
        XCTAssertTrue(sheet.dontAllow.isEnabled, "Don't Allow should always be available")
        sheet.dontAllow.tap()

        XCTAssertTrue(
            app.buttons["connect-health"].waitForExistence(timeout: 15),
            "Refusing access must leave a way to connect later"
        )
        XCTAssertEqual(
            status.label,
            "Not connected",
            "A refused request must not be presented as a connected source"
        )

        guard isReleaseBuild(app) else { return }
        app.tabBars.buttons["Review"].tap()
        let sleep = app.staticTexts["tile-sleep-hours"]
        XCTAssertTrue(sleep.waitForExistence(timeout: 20), "Sleep tile never appeared")
        XCTAssertEqual(sleep.label, "—", "A disconnected source must not produce a sleep figure")
    }

    /// SRC-04: HealthKit never reports which reads were granted, so a partial
    /// grant is indistinguishable from a full one at the API. This pins the
    /// resulting behaviour: the app still calls itself connected, and its
    /// status copy must not promise data the user withheld.
    func testGrantingOnlySleepStillConnects() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-has_completed_onboarding", "YES"]
        app.launch()
        app.tabBars.buttons["Settings"].tap()

        let status = app.staticTexts["status-health"]
        XCTAssertTrue(status.waitForExistence(timeout: 45), "Health row never appeared")
        try skipUnlessUnauthorized(status)

        app.buttons["connect-health"].tap()

        let sheet = HealthAuthSheet(app: app)
        XCTAssertTrue(sheet.waitUntilPresented(), "Health Access sheet never appeared")

        XCTAssertTrue(sheet.row("Sleep").waitForExistence(timeout: 5), "No Sleep row on the sheet")
        sheet.turnOn("Sleep")

        XCTAssertTrue(sheet.isOn("Sleep"), "Sleep did not switch on")
        for withheld in ["Steps", "ExerciseMinutes", "HeartRate"] {
            XCTAssertFalse(sheet.isOn(withheld), "\(withheld) should still be off before Allow is tapped")
        }

        sheet.tapAllowOnceEnabled(self)

        let connected = NSPredicate(format: "label != %@", "Not connected")
        expectation(for: connected, evaluatedWith: app.staticTexts["status-health"])
        waitForExpectations(timeout: 15)

        XCTAssertEqual(
            app.staticTexts["status-health"].label,
            "Uses the data you allow in Health",
            """
            A partial grant must not claim every requested type is readable. \
            HealthKit does not disclose which read permissions were granted.
            """
        )
    }

    /// Authorization outlives app uninstall, so a simulator that has already
    /// answered the sheet can't exercise these paths. Skip rather than fail:
    /// that is the environment being dirty, not the app being wrong.
    private func skipUnlessUnauthorized(_ status: XCUIElement) throws {
        try XCTSkipUnless(
            status.label == "Not connected",
            """
            Health is already authorized on this simulator, so the grant sheet \
            won't appear. Run `xcrun simctl erase <udid>` first, or use \
            scripts/health-permissions.sh, which erases between cases.
            """
        )
    }
}
