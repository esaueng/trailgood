import XCTest

/// Saving hikes to Apple Health, with the real one of the simulator and Apple's own question.
@MainActor
final class HealthUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    /// Off again: with it on, the question before deleting has other answers, and the other tests don't expect those.
    override func tearDown() async throws {
        let edition = try TestEdition()
        defer { edition.remove() }
        let app = edition.app()
        app.terminate()
        launchToHike(app)
        turnOff(in: app)
    }

    func testSaysSoWhenAppleHealthIsRefused() throws {
        let app = try launchUnasked()
        openSettings(in: app)
        let health = app.switches["Save hikes to Apple Health"]
        XCTAssertEqual(health.value as? String, "0")
        turn(health)
        answer(allow: false, in: app)
        let notice = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'TrailGood isn’t allowed to save hikes to Apple Health.'")
        ).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertEqual(health.value as? String, "0")
        // Apple asks only once, so another tap can't turn it on either.
        turn(health)
        sleep(2)
        XCTAssertEqual(health.value as? String, "0")
        XCTAssertFalse(addButton(in: app).exists)
        app.terminate()
        launchToHike(app)
        openSettings(in: app)
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertEqual(health.value as? String, "0")
    }

    func testAddsFinishedHikesAndRemovesOne() throws {
        let app = try launchUnasked()
        // Finished with the switch off, so it isn't there.
        hike(in: app)
        openTheLastHike(in: app)
        app.buttons["Delete this hike"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Delete here and in Apple Health"].exists)
        app.buttons["Keep it"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForNonExistence(timeout: 5))

        // An open hike has no tabs.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Find"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Find"].firstMatch.tap()
        openSettings(in: app)
        let health = app.switches["Save hikes to Apple Health"]
        turn(health)
        answer(allow: true, in: app)
        let add = addButton(in: app)
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertEqual(health.value as? String, "1")
        for _ in 0..<4 where !add.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        add.tap()
        let added = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' added.'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 30))
        // None is left to add twice, also after a restart.
        XCTAssertFalse(add.exists)
        app.terminate()
        launchToHike(app)
        openSettings(in: app)
        XCTAssertTrue(health.waitForExistence(timeout: 5))
        XCTAssertEqual(health.value as? String, "1")
        XCTAssertFalse(add.waitForExistence(timeout: 2))

        app.buttons["My hikes"].firstMatch.tap()
        openTheLastHike(in: app)
        deleteLast("Delete here and in Apple Health", in: app)
        // The app says so when it wasn't there.
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
    }

    func testSavesAHikeWhenItEndsAndCanLeaveItThere() throws {
        let app = try launchUnasked()
        openSettings(in: app)
        turn(app.switches["Save hikes to Apple Health"])
        answer(allow: true, in: app)
        app.navigationBars.buttons.firstMatch.tap()
        hike(in: app)
        openTheLastHike(in: app)
        deleteLast("Delete only here", in: app)
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
    }

    // MARK: Steps

    /// With the switch off, and Apple Health never asked.
    private func launchUnasked() throws -> XCUIApplication {
        place(Self.onTrail)
        let app = try appWithTrails()
        launchToHike(app)
        turnOff(in: app)
        app.terminate()
        app.resetAuthorizationStatus(for: .health)
        sleep(2)
        launchToHike(app)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        return app
    }

    private func turnOff(in app: XCUIApplication) {
        endAnyHike(in: app)
        if app.buttons["Find"].firstMatch.exists { app.buttons["Find"].firstMatch.tap() }
        openSettings(in: app)
        let health = app.switches["Save hikes to Apple Health"]
        XCTAssertTrue(health.waitForExistence(timeout: 5))
        if health.value as? String == "1" { turn(health) }
        XCTAssertTrue(health.wait(for: \.isOff, toEqual: true, timeout: 5))
    }

    private func openSettings(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Apple Health"].waitForExistence(timeout: 5))
    }

    /// The words of the switch don't turn it.
    private func turn(_ health: XCUIElement) {
        health.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// Apple's screen lies in the app, but says of its buttons that something covers them.
    private func answer(allow: Bool, in app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["Health Access"].waitForExistence(timeout: 10))
        // It moves up first.
        sleep(1)
        func press(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 5))
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        if allow { press(app.staticTexts["Select All 3 Topics"]) }
        app.tables.firstMatch.swipeUp()
        sleep(1)
        press(app.buttons[allow ? "Allow" : "Don’t Allow"])
        if !allow { press(app.alerts.buttons["OK"]) }
        XCTAssertTrue(app.navigationBars["Health Access"].waitForNonExistence(timeout: 10))
    }

    private func addButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add ' AND label CONTAINS 'finished hike'"))
            .firstMatch
    }

    /// Long enough to be kept, from the list to My hikes.
    private func hike(in app: XCUIApplication) {
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        walk(Array(Self.trail))
        app.buttons["Pause or end"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["My hikes"].waitForExistence(timeout: 5))
    }

    private func hikes(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cedar Run Nature Trail'"))
    }

    private func openTheLastHike(in app: XCUIApplication) {
        XCTAssertTrue(hikes(in: app).firstMatch.waitForExistence(timeout: 10))
        hikes(in: app).firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete this hike"].waitForExistence(timeout: 5))
    }

    /// The hike that is open. Both answers have to be there.
    private func deleteLast(_ answer: String, in app: XCUIApplication) {
        app.buttons["Delete this hike"].tap()
        // Right after a hike the app may still be saving it.
        XCTAssertTrue(app.buttons["Delete here and in Apple Health"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Delete only here"].exists && app.buttons["Keep it"].exists)
        app.buttons[answer].tap()
        XCTAssertTrue(app.buttons["Delete this hike"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["My hikes"].waitForExistence(timeout: 5))
    }
}

extension XCUIElement {
    fileprivate var isOff: Bool { value as? String == "0" }
}
