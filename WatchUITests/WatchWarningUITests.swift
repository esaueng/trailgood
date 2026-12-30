import XCTest

/// Closed parts and closed trails, on the real closures of the pack.
@MainActor
final class WatchWarningUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testAClosedPartAhead() { walkToAClosedPart() }
    func testAClosedPartAheadWithLargeText() { walkToAClosedPart(largeText: true) }
    func testAClosedPartAheadWithTheWristDown() { walkToAClosedPart(isDimmed: true) }
    func testAClosedPartAheadWithTheWristDownAndLargeText() { walkToAClosedPart(largeText: true, isDimmed: true) }

    private func walkToAClosedPart(largeText: Bool = false, isDimmed: Bool = false) {
        let begin = Self.towardsDeadEnd[0]
        place(begin)
        func picture(_ name: String) {
            self.picture((isDimmed ? "dimmed-" : "") + name + (largeText ? "-large" : ""))
        }
        endAnyHike(launch())
        // For the whole hike, as watchOS starts the app again without them when it is killed.
        let app = launch(["-withoutReroutes", "YES", "-dimmed", isDimmed ? "YES" : "NO"], largeText: largeText)
        let start = app.buttons["Start hike"].firstMatch
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: begin) { start.exists }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Partly closed'")).firstMatch.exists)
        picture("partly-closed")
        start.tap()

        // First what is closed.
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Partly closed:'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), app.debugDescription)
        picture("asks-partly-closed")
        tap("Start hike", in: app)
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: begin) { face(app).exists }
        stand(at: begin, untilFaceSays: "On the trail", in: app)
        if isDimmed { picture("on-the-trail") }

        walk(Self.towardsDeadEnd)
        XCTAssertTrue(face(app).label.hasPrefix("Closed ahead"), face(app).label)
        picture("closed-ahead")
        if !isDimmed {
            // It stays until something is done about it.
            sleep(7)
            XCTAssertTrue(shows("Way back", in: app), app.debugDescription)
            tap("Way back", in: app)
            sleep(1)
            XCTAssertFalse(shows("Way back", in: app))
            XCTAssertTrue(face(app).label.hasPrefix("Closed ahead"), face(app).label)
            picture("closed-ahead-way-back")
            face(app).tap()
            sleep(2)
            picture("closed-ahead-map")
            app.buttons["Close the map"].tap()
        }

        // Off the trail the closed part near it is still named.
        let beside: Place = (45.1089, -84.3834)
        stand(at: beside, untilFaceSays: "Off the trail", in: app)
        XCTAssertTrue(face(app).label.localizedCaseInsensitiveContains("closed"), face(app).label)
        picture("off-the-trail-near-closed")
        endAnyHike(launch())
    }

    /// The real closure has a signed way around, which begins right before it. So nobody is told to turn around, but the
    /// closed part is named.
    func testAClosedPartWithAWayAround() {
        let begin = Self.towardsClosed[12]
        place(begin)
        let app = launch()
        endAnyHike(app)
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: begin) { app.buttons["Start hike"].firstMatch.exists }
        app.buttons["Start hike"].firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Partly closed:'")).firstMatch
                .waitForExistence(timeout: 20))
        tap("Start hike", in: app)
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: begin) { face(app).exists }
        stand(at: begin, untilFaceSays: "On the trail", in: app)
        walk(Array(Self.towardsClosed[12...20]))
        XCTAssertTrue(face(app).label.contains("Closed part"), face(app).label)
        picture("closed-part-nearby")
        endAnyHike(app)
    }

    func testWhatCannotStartHere() {
        // Far from all of them.
        place((44.0, -84.0))
        let app = launch()
        endAnyHike(app)
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: (44.0, -84.0)) { app.staticTexts["Trails near you"].exists }
        // On the smallest watch the first one can be below the screen.
        reach(app.buttons.matching(NSPredicate(format: "label CONTAINS ' away'")), in: app).tap()
        let start = app.buttons["Start hike"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        picture("too-far")
        tap("Start hike", in: app)
        XCTAssertTrue(app.staticTexts["Start the hike when you get there."].waitForExistence(timeout: 25))
        picture("asks-too-far")
        tap("Not now", in: app)
        XCTAssertFalse(face(app).exists)
    }

    /// The first place of a trail that is closed from end to end.
    func testAClosedTrailCannotStart() {
        let closed: Place = (44.885281, -83.675022)
        place(closed)
        let app = launch()
        endAnyHike(app)
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: closed) { app.staticTexts["Trails"].exists == false }
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chippewa Hills Pathway'"))
        reach(row, in: app).tap()
        XCTAssertTrue(app.buttons["Find another trail"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Start hike"].exists)
        picture("closed")
        tap("Find another trail", in: app)
        XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 10))
    }
}
