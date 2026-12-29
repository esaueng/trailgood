import XCTest

/// The list with all of Michigan, and closures that nobody has read for a while.
@MainActor
final class WatchTrailsUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testTheWayToATrailWithoutALocation() throws { try findByRegion() }
    func testTheWayToATrailWithoutALocationWithLargeText() throws { try findByRegion(largeText: true) }

    private func findByRegion(largeText: Bool = false) throws {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        endAnyHike(launch())
        let edition = try TestEdition(daysOld: 10)
        addTeardownBlock { @MainActor in edition.remove() }
        let app = launch(["-withoutLocation", "YES"], largeText: largeText, with: edition)
        XCTAssertTrue(app.buttons["open-map"].waitForExistence(timeout: 20), app.debugDescription)
        picture("no-location")
        // With large text the way to the map takes most of the screen.
        let old = reach(app.descendants(matching: .any).matching(identifier: "old-closures"), in: app)
        XCTAssertTrue(old.label.contains("Open TrailGood on your iPhone to get new ones."), old.label)
        // 2,831 rows from A to Z would be no way to one of them.
        let regions = app.buttons.matching(NSPredicate(format: "label MATCHES '.*, [0-9,]+ trails?'"))
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Au Sable'")), in: app)
        picture("regions")
        XCTAssertLessThanOrEqual(regions.count, 13)
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Northeast Michigan'")), in: app).tap()
        XCTAssertTrue(app.staticTexts["Northeast Michigan (Alpena area)"].waitForExistence(timeout: 5))
        sleep(1)
        picture("region")
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clear Lake State Park'")), in: app).tap()
        XCTAssertTrue(app.staticTexts["Clear Lake State Park"].waitForExistence(timeout: 5))
        sleep(1)
        picture("place")
        let trail = app.buttons.matching(NSPredicate(format: "label CONTAINS 'mi' AND NOT label CONTAINS 'away'"))
        reach(trail, in: app).tap()
        let notice = app.descendants(matching: .any)["notice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        picture("trail")
        // Without a location it says nothing of how far away that is.
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'away'")).firstMatch.exists)
    }

    /// The list and the page say it, and the map has dots.
    func testATrailThatMayBePrivate() throws {
        endAnyHike(launch())
        let why = "No record that we use shows all of this land as public"
        let edition = try TestEdition(doubted: ["canada-creek-nature-trail": why])
        addTeardownBlock { @MainActor in edition.remove() }
        let app = launch(["-withoutLocation", "YES"], with: edition)
        XCTAssertTrue(app.staticTexts["Trails"].waitForExistence(timeout: 20), app.debugDescription)
        for step in ["Northeast Michigan", "Clear Lake State Park"] {
            reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", step)), in: app).tap()
            sleep(1)
        }
        let trail = reach(app.buttons.matching(NSPredicate(format: "label CONTAINS 'May be private'")), in: app)
        picture("may-be-private-list")
        trail.tap()
        let land = app.descendants(matching: .any)["land"].firstMatch
        XCTAssertTrue(land.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(land.label, "May be private, \(why). Follow the signs there. On the map its line has dots.")
        app.swipeUp(velocity: .slow)
        sleep(1)
        picture("may-be-private")
        app.swipeUp()
        sleep(1)
        picture("may-be-private-map")
    }

    /// Before the start as a question, and on the trail as one quiet line.
    func testOldClosuresOnTheTrail() throws {
        endAnyHike(launch())
        let edition = try TestEdition(daysOld: 10)
        addTeardownBlock { @MainActor in edition.remove() }
        place(Self.onTrail)
        let app = launch(with: edition)
        XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 20))
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        let start = app.buttons["Start hike"].firstMatch
        allow(in: app, standingAt: Self.onTrail) { start.exists }
        start.tap()
        XCTAssertTrue(app.staticTexts["Closures are old"].waitForExistence(timeout: 20), app.debugDescription)
        picture("asks-old-closures")
        tap("Start hike", in: app)
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        openButtons(app)
        let old = app.staticTexts.matching(identifier: "old-closures")
        XCTAssertTrue(old.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(old.firstMatch.label.hasPrefix("Closures are old, last read on "), old.firstMatch.label)
        reach(old, in: app)
        picture("old-closures-on-the-trail")
        endAnyHike(app)
    }

    /// The nearest dozen, and then the way to all others.
    func testTheNearestTrails() throws {
        endAnyHike(launch())
        let edition = try TestEdition(daysOld: 10)
        addTeardownBlock { @MainActor in edition.remove() }
        // In Detroit, among hundreds.
        let detroit: Place = (42.3400, -83.0500)
        place(detroit)
        let app = launch(with: edition)
        XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 20))
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: detroit) { app.staticTexts["Trails"].exists == false }
        sleep(1)
        picture("near-many")
        let all = reach(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All of Michigan'")), in: app, isFar: true)
        picture("all-of-michigan")
        all.tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Au Sable'")).firstMatch
                .waitForExistence(timeout: 5))
        // One park is no list.
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Isle Royale'")), in: app).tap()
        XCTAssertTrue(app.staticTexts["Isle Royale National Park"].waitForExistence(timeout: 5))
        let far = app.buttons.matching(NSPredicate(format: "label CONTAINS 'away'")).firstMatch
        XCTAssertTrue(far.waitForExistence(timeout: 5), app.debugDescription)
        picture("isle-royale")
    }
}
