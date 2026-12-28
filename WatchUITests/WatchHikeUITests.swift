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

        turnPage(app, down: false)
        XCTAssertTrue(app.buttons["Way back"].exists)
        picture("buttons")
        app.buttons["Way back"].tap()
        stand(at: Self.trail[7], untilFaceSays: "to the start", in: app)
        picture("way-back")
        face(app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["map"].firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        picture("map")
        tap("Whole map", in: app)
        sleep(1)
        picture("whole-map")
        turnPage(app, down: true)
        turnPage(app, down: false)
        XCTAssertTrue(face(app).waitForExistence(timeout: 5))
        turnPage(app, down: false)
        tap("Keep hiking", in: app)

        // A break lasts until the hiker goes on, also when the app is killed.
        turnPage(app, down: false)
        tap("Pause or end", in: app)
        stand(at: Self.trail[7], untilFaceSays: "Paused", in: app)
        picture("paused")
        app = launch()
        stand(at: Self.trail[7], untilFaceSays: "Paused", in: app)
        tap("Keep hiking", in: app)
        stand(at: Self.trail[7], untilFaceSays: "On the trail", in: app)

        turnPage(app, down: false)
        tap("Pause or end", in: app)
        tap("End hike", in: app)
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 10))
        sleep(1)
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
        let start = app.buttons["start-anywhere"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        start.tap()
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
        turnPage(app, down: false)
        tap("Way back", in: app)
        stand(at: Self.trail[7], untilFaceSays: "to the start", in: app)
        picture("way-back-without-a-trail")
        turnPage(app, down: true)
        XCTAssertTrue(app.descendants(matching: .any)["map"].firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        picture("map-without-a-trail")
        tap("Whole map", in: app)
        sleep(1)
        picture("whole-map-without-a-trail")
        turnPage(app, down: false)
        turnPage(app, down: false)
        // Far enough to be worth saving.
        walk(Self.trail[3...7].reversed())
        tap("Pause or end", in: app)
        tap("End hike", in: app)
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 10))
        let name = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hike near '"))
        XCTAssertTrue(name.firstMatch.exists)
        picture("saved-without-a-trail")
        tap("Done", in: app)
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
        allow(in: app, standingAt: Self.onTrail) { app.staticTexts["Trails"].exists == false }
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
        turnPage(app, down: false)
        picture("buttons-large")
        tap("Pause or end", in: app)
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
        place(Self.onTrail)
        let app = launch(["-withoutHealth", "YES"])
        endAnyHike(app)
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        let start = app.buttons["Start hike"].firstMatch
        allow(in: app, standingAt: Self.onTrail) { start.exists }
        start.tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        walk(Array(Self.trail.prefix(3)))
        turnPage(app, down: false)
        let missing = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'won’t save this hike in Apple Health'"))
        XCTAssertTrue(missing.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        picture("without-health")

        tap("Pause or end", in: app)
        tap("End hike", in: app)
        XCTAssertTrue(app.buttons["Stop without saving"].waitForExistence(timeout: 5))
        picture("hardly-left")
        tap("Keep hiking", in: app)
        stand(at: Self.trail[2], untilFaceSays: "On the trail", in: app)
        endAnyHike(app)
        XCTAssertTrue(app.buttons["Start hike"].firstMatch.waitForExistence(timeout: 10))
    }
}
