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
        // Pictures of the simulator have no round corners, but a watch does.
        let corners: [Double: Double] = [162: 29, 176: 39, 187: 47, 205: 48]
        let corner = corners[all.width] ?? 53
        let own = min(25, frame.height / 2)
        let (left, up) = (corner - frame.minX - own, corner - (all.maxY - frame.maxY) - own)
        XCTAssertLessThanOrEqual(
            hypot(max(left, 0), max(up, 0)) + own, corner + 0.5, "\(button) in the corner: \(frame)")
    }

    /// The list of trails, or what comes before it.
    private func goToTheList(_ app: XCUIApplication, near: Bool = false) {
        let next = app.buttons[near ? "Show the nearest" : "All of Michigan"].firstMatch
        if app.staticTexts["Trails near you"].waitForExistence(timeout: 4) { next.tap() }
        let list = app.buttons.matching(NSPredicate(format: "identifier == 'start-anywhere' OR label == 'Start hike'"))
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

    /// The iPhone says it while the picker is there. Before the hiker has moved anything it comes to the middle.
    func testAChoiceFromTheIPhoneComesToTheMiddle() throws {
        let app = try openAsNew(hearing: "map") { app in
            // The row only goes to the side, so this moves nothing.
            let row = app.windows.firstMatch
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(
                forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            XCTAssertTrue(self.isInTheMiddle("ring", app))
        }
        XCTAssertTrue(isInTheMiddle("map", app), app.debugDescription)
        XCTAssertFalse(look("ring", app).isSelected)
        picture("first-from-the-iphone")
        // What is tapped now counts.
        pick("ring", app)
        goToTheList(app)
        let row = reach(app.buttons.matching(identifier: "hike-screen"), in: app, isFar: true)
        XCTAssertTrue(row.label.contains("Ring"), row.label)
    }

    /// The row stays where the hiker has moved it.
    func testAChoiceFromTheIPhoneMovesNothingUnderTheFinger() throws {
        let app = try openAsNew(hearing: "map") { app in
            swipe(left: true, app)
            swipe(left: true, app)
            XCTAssertTrue(isInTheMiddle("number", app))
        }
        XCTAssertTrue(isInTheMiddle("number", app), app.debugDescription)
        swipe(left: false, app)
        picture("first-from-the-iphone-moved")
        XCTAssertTrue(isInTheMiddle("map", app) && look("map", app).isSelected)
    }

    /// - Parameter before: What the hiker does until the iPhone says its choice.
    private func openAsNew(hearing name: String, _ before: (XCUIApplication) -> Void) throws -> XCUIApplication {
        let file = URL.temporaryDirectory.appending(path: "screen-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        endAnyHike(launch())
        let app = launch(["-asNew", "YES"], isFirstOpening: true) { $0.launchEnvironment["SCREEN_FROM"] = file.path }
        XCTAssertTrue(look("ring", app).waitForExistence(timeout: 20), app.debugDescription)
        sleep(1)
        before(app)
        try name.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(look(name, app).wait(for: \.isSelected, toEqual: true, timeout: 10), app.debugDescription)
        sleep(1)
        return app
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
        isInSight("Start hike", app)
        start.tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) {
            picture("allow")
            XCTAssertFalse(app.buttons["Not now"].exists)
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
        // The hike is there before Apple's questions are answered, behind them.
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        allow(in: app, standingAt: Self.onTrail) {
            face(app).exists && !system.alerts.firstMatch.waitForExistence(timeout: 3)
        }
        // What this watch still needs for it is asked over the hike, never over the picker.
        if app.buttons["Not now"].firstMatch.waitForExistence(timeout: 6) { app.buttons["Not now"].firstMatch.tap() }
        sleep(1)
        XCTAssertFalse(look("ring", app).exists)
        picture("from-the-iphone")
        endAnyHike(app)
        app = launch(isFirstOpening: true)
        XCTAssertTrue(look("ring", app).waitForExistence(timeout: 20), app.debugDescription)
    }

    /// Without the location there are the regions, and the picker is at the end of the list.
    func testPickAnotherOneInTheList() {
        let app = openAsNew(["-withoutLocation", "YES"])
        pick("ring", app)
        goToTheList(app)
        reach(app.buttons.matching(identifier: "start-anywhere"), in: app)
        picture("list-without-a-place")
        let row = reach(app.buttons.matching(identifier: "hike-screen"), in: app, isFar: true)
        XCTAssertTrue(row.label.contains("Ring"), row.label)
        picture("list-end")
        row.tap()
        XCTAssertTrue(look("ring", app).waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        XCTAssertTrue(look("ring", app).isSelected)
        picture("setting")
        pick("map", app)
        let named = NSPredicate(format: "identifier == 'hike-screen' AND label CONTAINS 'Map first'")
        XCTAssertTrue(app.buttons.matching(named).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(look("map", app).exists)
    }

    /// Apple's question only comes on a watch that was never asked, and only when it is connected to an iPhone with TrailGood.
    /// On one that was asked: end the app, and then `xcrun simctl privacy <watch> reset location app.trailgood.watchkitapp`.
    func testShowTheNearest() throws {
        place(Self.onTrail)
        let app = openAsNew()
        pick("ring", app)
        try XCTSkipUnless(
            app.staticTexts["Trails near you"].waitForExistence(timeout: 5), "This watch was asked already")
        picture("near-you")
        isInSight("Show the nearest", app)
        app.buttons["Show the nearest"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Finding you"].waitForExistence(timeout: 5), app.debugDescription)
        picture("near-you-asked")
        // Some simulators keep the question to themselves: the log of locationd has "AutoPrompt posted" then.
        try XCTSkipUnless(
            XCUIApplication(bundleIdentifier: "com.apple.Carousel").alerts.firstMatch.waitForExistence(timeout: 15),
            "watchOS doesn't show its question here")
        allow(in: app, standingAt: Self.onTrail) { app.buttons["Start hike"].firstMatch.exists }
    }

    /// The way without the location is seen to be there, but none of its words is cut.
    private func peeksIn(_ button: String, _ app: XCUIApplication) {
        let (frame, all) = (app.buttons[button].firstMatch.frame, app.windows.firstMatch.frame)
        XCTAssertTrue((10...14).contains(all.maxY - frame.minY), "\(button): \(frame) in \(all)")
    }

    func testNearYou() throws {
        let app = openAsNew()
        pick("ring", app)
        try XCTSkipUnless(
            app.staticTexts["Trails near you"].waitForExistence(timeout: 5), "This watch was asked already")
        picture("near-you")
        isInSight("Show the nearest", app)
        peeksIn("All of Michigan", app)
        reach(app.buttons.matching(identifier: "All of Michigan"), in: app)
        turnPage(app, down: true)
        picture("near-you-2")
    }

    func testTheList() { readTheList() }
    func testTheListWithLargeText() { readTheList(largeText: true) }

    /// The trail right here, a hike without a trail, the nearest ones, all of Michigan, the hike screen, and what the data is last.
    private func readTheList(largeText: Bool = false) {
        place(Self.onTrail)
        endAnyHike(launch())
        let app = launch(largeText: largeText)
        let end = largeText ? "-large" : ""
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: Self.onTrail) { app.buttons["Start hike"].firstMatch.exists }
        sleep(1)
        picture("trailhead\(end)")
        isInSight("Start hike", app)
        reach(app.buttons.matching(identifier: "Start hike"), in: app)
        reach(app.buttons.matching(identifier: "start-anywhere"), in: app)
        picture("list-anywhere\(end)")
        reach(app.buttons.matching(NSPredicate(format: "label CONTAINS 'mi away'")), in: app)
        turnPage(app, down: true)
        picture("list-near\(end)")
        // From the end, as a fast swipe goes past the ones before.
        for name in ["About the data", "hike-screen", "All of Michigan"] {
            let named = NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", name, name)
            reach(app.buttons.matching(named), in: app, isFar: name == "About the data", up: name != "About the data")
            if name == "About the data" { picture("list-end\(end)") }
        }
    }

    func testLargeText() {
        let app = openAsNew(largeText: true)
        picture("first-ring-large")
        look("ring", app).tap()
        if app.staticTexts["Trails near you"].waitForExistence(timeout: 4) {
            picture("near-you-large")
            isInSight("Show the nearest", app)
            peeksIn("All of Michigan", app)
            reach(app.buttons.matching(identifier: "All of Michigan"), in: app)
            picture("near-you-large-2")
        }
    }

    func testThePermission() throws { try readThePermission() }
    func testThePermissionWithLargeText() throws { try readThePermission(largeText: true) }

    /// It is closed again, so that the next test still finds it.
    private func readThePermission(largeText: Bool = false) throws {
        place(Self.onTrail)
        endAnyHike(launch())
        for hasTrail in [true, false] {
            let app = launch(largeText: largeText)
            if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
            allow(in: app, standingAt: Self.onTrail) { app.buttons["Start hike"].firstMatch.exists }
            if hasTrail {
                app.buttons["Start hike"].firstMatch.tap()
            } else {
                reach(app.buttons.matching(identifier: "hike-screen"), in: app, isFar: true)
                reach(app.buttons.matching(identifier: "start-anywhere"), in: app, up: true).tap()
            }
            guard app.buttons["Allow and start"].waitForExistence(timeout: 8) else {
                endAnyHike(app)
                throw XCTSkip("Everything was allowed already")
            }
            sleep(1)
            picture("allow\(hasTrail ? "" : "-without-a-trail")\(largeText ? "-large" : "")")
            isInSight("Allow and start", app)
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
