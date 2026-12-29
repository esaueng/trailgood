import XCTest

/// What comes before the list of trails in a new app: the three hike screens to pick from, and then the trails near you.
@MainActor
final class WatchFirstOpeningUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    /// As on a watch that has never had the app, but for what watchOS was told before.
    private func openAsNew(_ arguments: [String] = [], largeText: Bool = false) -> XCUIApplication {
        endAnyHike(launch())
        let app = launch(["-asNew", "YES"] + arguments, largeText: largeText, isFirstOpening: true)
        XCTAssertTrue(look("ring", app).waitForExistence(timeout: 20), app.debugDescription)
        sleep(1)
        return app
    }

    private func look(_ name: String, _ app: XCUIApplication) -> XCUIElement { app.buttons["look-\(name)"].firstMatch }

    private func isInTheMiddle(_ name: String, _ app: XCUIApplication) -> Bool {
        look(name, app).exists && abs(look(name, app).frame.midX - app.windows.firstMatch.frame.midX) < 4
    }

    private func swipe(left: Bool, _ app: XCUIApplication) {
        if left { app.swipeLeft() } else { app.swipeRight() }
        sleep(1)
    }

    /// All of the button, without scrolling.
    private func isInSight(_ button: String, _ app: XCUIApplication) {
        let (frame, all) = (app.buttons[button].firstMatch.frame, app.windows.firstMatch.frame)
        XCTAssertTrue(all.contains(frame), "\(button): \(frame)")
    }

    /// The list of trails, or what comes before it.
    private func goToTheList(_ app: XCUIApplication, near: Bool = false) {
        let next = app.buttons[near ? "Show the nearest" : "All of Michigan"].firstMatch
        if app.staticTexts["Find trails near you"].waitForExistence(timeout: 4) { next.tap() }
        let list = app.descendants(matching: .any).matching(
            NSPredicate(format: "label IN {'Trails', 'Trails near you', 'Other trails', 'Start hike'}"))
        XCTAssertTrue(list.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(look("ring", app).exists)
    }

    func testSwipeAndPick() {
        let app = openAsNew()
        XCTAssertTrue(isInTheMiddle("ring", app))
        // Nobody has picked one yet.
        XCTAssertFalse(look("ring", app).isSelected)
        picture("first-ring")
        swipe(left: true, app)
        XCTAssertTrue(isInTheMiddle("map", app), app.debugDescription)
        picture("first-map")
        // One at a time, however fast the finger is.
        app.swipeLeft(velocity: .fast)
        sleep(1)
        XCTAssertTrue(isInTheMiddle("number", app))
        picture("first-number")
        swipe(left: false, app)
        XCTAssertTrue(isInTheMiddle("map", app))
        look("map", app).tap()
        usleep(500_000)
        picture("first-grown")
        goToTheList(app)
        picture("first-list")
    }

    func testTurnTheCrown() {
        let app = openAsNew()
        for name in ["map", "number"] {
            XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
            sleep(2)
            XCTAssertTrue(isInTheMiddle(name, app), "\(name): \(app.debugDescription)")
        }
        XCUIDevice.shared.rotateDigitalCrown(delta: -0.5)
        sleep(2)
        XCTAssertTrue(isInTheMiddle("map", app))
        // A tap on one that peeks in only brings it to the middle.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.4)).tap()
        sleep(1)
        XCTAssertTrue(isInTheMiddle("number", app), app.debugDescription)
        look("number", app).tap()
        goToTheList(app)
    }

    /// Brings one to the middle and picks it.
    private func pick(_ name: String, _ app: XCUIApplication) {
        for left in [true, true, false, false] where !isInTheMiddle(name, app) { swipe(left: left, app) }
        XCTAssertTrue(isInTheMiddle(name, app), app.debugDescription)
        look(name, app).tap()
    }

    func testRingComesToTheHike() { comesToTheHike("ring") }
    func testMapFirstComesToTheHike() { comesToTheHike("map") }
    func testBigNumberComesToTheHike() { comesToTheHike("number") }

    private func comesToTheHike(_ name: String) {
        place(Self.onTrail)
        let app = openAsNew()
        pick(name, app)
        goToTheList(app, near: true)
        let start = app.buttons["Start hike"].firstMatch
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: Self.onTrail) { start.exists }
        sleep(1)
        picture("trailhead")
        start.tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) {
            picture("allow")
            tap("Allow and start", in: app)
        }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        picture("hike-\(name)")
        face(app).press(forDuration: 1)
        XCTAssertTrue(look(name, app).waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
        XCTAssertTrue(look(name, app).isSelected && isInTheMiddle(name, app))
        picture("hold-\(name)")
        look(name, app).tap()
        endAnyHike(app)
    }

    /// Whoever leaves the app on it sees it again. After it was answered it never comes back.
    func testComesUntilOneIsPicked() {
        _ = openAsNew()
        var app = launch(isFirstOpening: true)
        XCTAssertTrue(look("ring", app).waitForExistence(timeout: 20))
        sleep(1)
        look("ring", app).tap()
        goToTheList(app)
        app = launch(isFirstOpening: true)
        goToTheList(app)
    }

    /// The hike is there at once, with the ring. The picker comes the next time.
    func testAHikeFromTheIPhoneComesFirst() {
        place(Self.onTrail)
        endAnyHike(launch())
        var app = launch(
            ["-asNew", "YES", "-otherDevice", "begins", "-otherTrail", "cedar-run-nature-trail"], isFirstOpening: true)
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        // What this watch still needs for it is asked over the hike, never over the picker.
        if app.buttons["Not now"].firstMatch.waitForExistence(timeout: 6) { app.buttons["Not now"].firstMatch.tap() }
        sleep(1)
        XCTAssertFalse(look("ring", app).exists)
        picture("from-the-iphone")
        endAnyHike(app)
        app = launch(isFirstOpening: true)
        XCTAssertTrue(look("ring", app).waitForExistence(timeout: 20), app.debugDescription)
    }

    /// Apple's question only comes on a watch that was never asked, and only with an iPhone next to it:
    /// `xcrun simctl privacy <watch> reset location app.trailgood.watchkitapp`.
    func testShowTheNearest() throws {
        place(Self.onTrail)
        let app = openAsNew()
        pick("ring", app)
        try XCTSkipUnless(
            app.staticTexts["Find trails near you"].waitForExistence(timeout: 5), "This watch was asked already")
        picture("near-you")
        isInSight("Show the nearest", app)
        app.buttons["Show the nearest"].firstMatch.tap()
        sleep(2)
        picture("near-you-asked")
        allow(in: app, standingAt: Self.onTrail) { app.buttons["Start hike"].firstMatch.exists }
    }

    func testNearYou() throws {
        let app = openAsNew()
        pick("ring", app)
        try XCTSkipUnless(
            app.staticTexts["Find trails near you"].waitForExistence(timeout: 5), "This watch was asked already")
        picture("near-you")
        isInSight("Show the nearest", app)
        reach(app.buttons.matching(identifier: "All of Michigan"), in: app)
        turnPage(app, down: true)
        picture("near-you-2")
    }

    func testLargeText() {
        let app = openAsNew(largeText: true)
        picture("first-ring-large")
        look("ring", app).tap()
        if app.staticTexts["Find trails near you"].waitForExistence(timeout: 4) {
            picture("near-you-large")
            isInSight("Show the nearest", app)
            reach(app.buttons.matching(identifier: "All of Michigan"), in: app)
            picture("near-you-large-2")
        }
    }

    func testWithTheWristDown() {
        let app = openAsNew(["-dimmed", "YES"])
        picture("first-dimmed")
        let before = XCUIScreen.main.screenshot().pngRepresentation
        sleep(3)
        // The minute can change.
        if before != XCUIScreen.main.screenshot().pngRepresentation {
            let again = XCUIScreen.main.screenshot().pngRepresentation
            sleep(3)
            XCTAssertEqual(again, XCUIScreen.main.screenshot().pngRepresentation, "Something moves")
        }
        XCTAssertTrue(app.exists)
    }
}
