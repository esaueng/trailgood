import XCTest

/// A hike with the watch alone. The app blocks every web request itself, so all of this happens without a connection.
@MainActor
final class WatchHikeUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testAHikeFromStartToSaved() {
        place(Self.onTrail)
        var app = launch()
        endAnyHike(app)
        picture("hikes")
        // Nothing asks for the location until the hiker does.
        let start = app.buttons["Start hike"].firstMatch
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: Self.onTrail) { start.exists }
        sleep(1)
        picture("at-the-trailhead")

        // One tap at the trailhead, and only the first time a question.
        start.tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) {
            picture("allow")
            tap("Allow and start", in: app)
        }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        picture("on-the-trail-start")
        walk(Array(Self.trail.dropLast(4)))
        XCTAssertTrue(face(app).label.contains("left"), face(app).label)
        picture("on-the-trail")

        stand(at: Self.offTrail, untilFaceSays: "Off the trail", in: app)
        picture("off-the-trail")

        // The app is killed mid-hike and goes on where it was. The fixes are saved every 15 seconds, and here that is a
        // large part of the hike.
        sleep(21)
        app = launch()
        stand(at: Self.offTrail, untilFaceSays: "Off the trail", in: app)
        stand(at: Self.trail[7], untilFaceSays: "On the trail", in: app)

        openButtons(app)
        XCTAssertTrue(app.buttons["Way back"].exists)
        picture("buttons")
        tap("Way back", in: app)
        stand(at: Self.trail[7], untilFaceSays: "to the start", in: app)
        picture("way-back")
        face(app).tap()
        XCTAssertTrue(map(app).waitForExistence(timeout: 5))
        sleep(2)
        picture("map")
        XCTAssertTrue(sight(app).hasPrefix("Around you, "), sight(app))
        XCUIDevice.shared.rotateDigitalCrown(delta: -0.3)
        sleep(2)
        picture("map-farther")
        seeAll(app)
        app.buttons["Close the map"].tap()
        XCTAssertTrue(face(app).waitForExistence(timeout: 5))
        openButtons(app)
        tap("Keep hiking", in: app)

        // A break lasts until the hiker goes on, also when the app is killed.
        openButtons(app)
        tap("Pause", in: app)
        stand(at: Self.trail[7], untilFaceSays: "Paused", in: app)
        picture("paused")
        app = launch()
        stand(at: Self.trail[7], untilFaceSays: "Paused", in: app)
        tap("Keep hiking", in: app)
        stand(at: Self.trail[7], untilFaceSays: "On the trail", in: app)

        // Ending takes two taps, without a break.
        openButtons(app)
        tap("End", in: app)
        XCTAssertTrue(app.staticTexts["End hike?"].waitForExistence(timeout: 5))
        picture("end")
        tap("End and save", in: app)
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 10))
        sleep(2)
        picture("saved")
        tap("Done", in: app)
        // Until the list is there in place of the hike.
        sleep(1)
        let waits = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'your iPhone once that is near'"))
        reach(waits, in: app)
        picture("waits-for-the-iphone")
    }

    /// From the top of the list, wherever the hiker is.
    func testAHikeWithoutATrail() {
        place(Self.onTrail)
        var app = launch()
        endAnyHike(app)
        // It is below the trails, and a fast swipe goes past it: from the end of the list back up.
        reach(app.buttons.matching(identifier: "hike-screen"), in: app, isFar: true)
        reach(app.buttons.matching(identifier: "start-anywhere"), in: app, up: true).tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 8) {
            picture("allow-without-a-trail")
            tap("Allow and start", in: app)
        }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "Hiking", in: app)
        walk(Array(Self.trail.dropLast(4)))
        XCTAssertTrue(face(app).label.contains("to the start"), face(app).label)
        picture("without-a-trail")
        // Nobody leaves a trail here.
        stand(at: Self.offTrail, untilFaceSays: "Hiking", in: app)
        sleep(21)
        app = launch()
        stand(at: Self.trail[7], untilFaceSays: "Hiking", in: app)
        openButtons(app)
        tap("Way back", in: app)
        stand(at: Self.trail[7], untilFaceSays: "to the start", in: app)
        picture("way-back-without-a-trail")
        face(app).tap()
        XCTAssertTrue(map(app).waitForExistence(timeout: 5))
        sleep(2)
        picture("map-without-a-trail")
        XCUIDevice.shared.rotateDigitalCrown(delta: -0.3)
        sleep(2)
        picture("map-farther-without-a-trail")
        app.buttons["Close the map"].tap()
        // Far enough to be worth saving.
        walk(Self.trail[3...7].reversed())
        openButtons(app)
        tap("Pause", in: app)
        tap("End hike", in: app)
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 10))
        picture("saved-without-a-trail")
        // Under the first screen.
        reach(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hike near '")), in: app)
        picture("saved-name")
        reach(app.buttons.matching(identifier: "Done"), in: app, up: true).tap()
    }

    /// Again and again, also while it is still busy going on after the last time.
    func testAHikeGoesOnAfterEveryCrash() {
        place(Self.onTrail)
        var app = launch()
        endAnyHike(app)
        let start = app.buttons["Start hike"].firstMatch
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: Self.onTrail) { start.exists }
        start.tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        walk(Array(Self.trail.prefix(5)))
        for crash in 1...8 {
            app = launch()
            XCTAssertTrue(face(app).waitForExistence(timeout: 20), "After crash \(crash): \(app.debugDescription)")
            if crash.isMultiple(of: 2) { walk(Array(Self.trail[4...5])) }
        }
        stand(at: Self.trail[5], untilFaceSays: "On the trail", in: app)
        endAnyHike(app)
    }

    func testScreensWithLargeText() {
        place(Self.onTrail)
        endAnyHike(launch())
        let app = launch(largeText: true)
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: Self.onTrail) { isSorted(app) }
        sleep(1)
        picture("at-the-trailhead-large")
        let button = reach(app.buttons.matching(identifier: "Start hike"), in: app)
        picture("start-large")
        button.tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) {
            picture("allow-large")
            tap("Allow and start", in: app)
        }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        // Far enough for a hike that is saved without a question.
        walk(Self.trail)
        walk(Self.trail.reversed().prefix(6).map { $0 })
        picture("on-the-trail-large")
        stand(at: Self.offTrail, untilFaceSays: "Off the trail", in: app)
        picture("off-the-trail-large")
        turnPage(app, down: true)
        picture("climb-large")
        turnPage(app, down: true)
        picture("numbers-large")
        turnPage(app, down: false)
        turnPage(app, down: false)
        openButtons(app)
        picture("buttons-large")
        tap("Pause", in: app)
        stand(at: Self.offTrail, untilFaceSays: "Paused", in: app)
        picture("paused-large")

        tap("End hike", in: app)
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 10))
        picture("saved-large")
        tap("Done", in: app)
        // Below all the trails.
        reach(app.buttons.matching(identifier: "About the data"), in: app, isFar: true).tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'OpenStreetMap'")).firstMatch.exists)
        picture("about-large")
    }

    /// Without a workout the hike is recorded and guided too, and the watch says what is missing.
    func testAHikeWithoutHealthThatHardlyBegan() {
        hardlyBegin("-withoutHealth", saying: "won’t save this hike in Apple Health", picture: "without-health")
    }

    /// It answers no question for minutes. The hike begins all the same, and everything can be tapped.
    func testAHikeWhileHealthHangs() {
        hardlyBegin("-healthHangs", saying: "Apple Health isn’t answering", picture: "health-hangs")
    }

    private func hardlyBegin(_ argument: String, saying words: String, picture name: String) {
        place(Self.onTrail)
        let app = launch([argument, "YES"])
        endAnyHike(app)
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        let start = app.buttons["Start hike"].firstMatch
        allow(in: app, standingAt: Self.onTrail) { start.exists }
        start.tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        walk(Array(Self.trail.prefix(3)))
        openButtons(app)
        let missing = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", words))
        XCTAssertTrue(missing.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        picture(name)

        reach(app.buttons.matching(identifier: "Pause"), in: app, up: true).tap()
        tap("End hike", in: app)
        XCTAssertTrue(app.staticTexts["Too short to save"].waitForExistence(timeout: 5))
        picture("hardly-left")
        tap("Keep hiking", in: app)
        stand(at: Self.trail[2], untilFaceSays: "On the trail", in: app)
        endAnyHike(app)
        XCTAssertTrue(app.buttons["Start hike"].firstMatch.waitForExistence(timeout: 10))
    }
}
