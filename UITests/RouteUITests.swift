import XCTest

/// Routes of the hiker's own: build one on the map and from the list, save it, hike it, and delete it.
@MainActor
final class RouteUITests: XCTestCase {
    private let route = "Evening walk"

    override func setUp() async throws { continueAfterFailure = false }

    func testBuildsSavesAndFollowsARoute() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        startClean(in: app)
        open("Cedar Run Nature Trail", in: app)
        startBuilding(in: app)
        let hint = app.staticTexts["hint"]
        XCTAssertTrue(hint.waitForTheTrails())
        XCTAssertTrue(hint.label.hasPrefix("Where do you start?"), hint.label)
        XCTAssertFalse(app.buttons["Save route"].exists)

        // Down the middle of the map there is a trail to tap somewhere, for the start and for where to go.
        tapTheTrail(in: app, along: 0.5) { hint.exists && hint.label.hasPrefix("Where to?") }
        XCTAssertFalse(app.buttons["Save route"].exists)
        tapTheTrail(in: app, along: 0.3) { app.buttons["Save route"].exists }
        button("There and back", in: app).tap()
        let figure = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'there and back'")).firstMatch
        XCTAssertTrue(figure.waitForExistence(timeout: 5))
        XCTAssertFalse(button("There and back", in: app).exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(button("There and back", in: app).waitForExistence(timeout: 5))
        button("There and back", in: app).tap()

        // Nothing built is lost by accident.
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Leave without saving?"].waitForExistence(timeout: 5))
        app.buttons["Keep building"].tap()
        XCTAssertTrue(app.buttons["Keep building"].waitForNonExistence(timeout: 5))
        save(as: route, suggested: "Cedar Run Nature Trail, there and back", in: app)

        // Saved, it is found again after the app was closed, in My hikes and in Search.
        XCTAssertTrue(app.staticTexts[route].waitForExistence(timeout: 5))
        app.terminate()
        launchToHike(app)
        app.buttons["Search"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("evening")
        let found = button(route, in: app)
        XCTAssertTrue(found.waitForTheTrails())
        XCTAssertTrue(found.label.contains("there and back"), found.label)
        found.tap()

        startHike(in: app)
        // Where it was tapped on the map can be further along the trail than the first few steps.
        let onIt = ["On the trail", "Off your route"]
        stand(at: Self.onTrail, until: "On your route", or: onIt, in: app)
        walk(Array(Self.trail.dropLast(4)))
        XCTAssertTrue((onIt + ["On your route"]).contains(app.staticTexts["status"].label))
        // Killed on the way, the app goes on with the same route.
        app.terminate()
        launchToHike(app)
        stand(at: Self.trail[7], until: "On your route", or: onIt, in: app)
        walk(Array(Self.trail[7...]))
        app.buttons["Pause or end"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        // The hike has the name of the route, and stays when that is deleted.
        XCTAssertTrue(app.staticTexts["My hikes"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", route)).count, 2)
        deleteRoutes(in: app)
        app.buttons["My hikes"].firstMatch.tap()
        let hike = button(route, in: app)
        XCTAssertTrue(hike.waitForExistence(timeout: 5))
        hike.tap()
        app.buttons["Delete this hike"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Your routes"].waitForExistence(timeout: 5))
    }

    /// A route tells how far it still is, about when it is done, and when it ends. Here from the parking to the end of
    /// the trail, but walked the other way.
    func testTellsHowFarTheRouteStillIs() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        startClean(in: app)
        open("Cedar Run Nature Trail", in: app)
        startBuilding(in: app)
        app.buttons["List"].tap()
        let list = app.scrollViews["route-list"]
        XCTAssertTrue(list.staticTexts["Where do you start?"].waitForTheTrails())
        list.buttons.firstMatch.tap()
        let north = list.buttons.matching(NSPredicate(format: "label BEGINSWITH 'North,'")).firstMatch
        for _ in 0..<2 {
            XCTAssertTrue(north.waitForExistence(timeout: 5))
            north.tap()
            sleep(1)
        }
        XCTAssertTrue(list.buttons.firstMatch.label.hasPrefix("South,"), "Not at the end of the trail")
        save(as: route, suggested: "Cedar Run Nature Trail, one way", in: app)

        XCTAssertTrue(app.staticTexts[route].waitForExistence(timeout: 5))
        sleep(1)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On your route", in: app)
        walk(Array(Self.trail.dropLast(3)))
        let line = app.staticTexts["status-line"]
        XCTAssertEqual(app.staticTexts["status"].label, "On your route")
        XCTAssertTrue(line.label.hasSuffix("along it."), line.label)
        for name in ["left", "to go, about, on level ground", "finish, about"] {
            let shown = figure(name, in: app)
            XCTAssertTrue(shown.exists, name)
            XCTAssertFalse(shown.label.contains("Not known"), shown.label)
        }

        // After the app was killed it is as far along as before.
        let left = figure("left", in: app).label
        app.terminate()
        launchToHike(app)
        stand(at: Self.trail[8], until: "On your route", in: app)
        XCTAssertEqual(figure("left", in: app).label, left)

        // No guess where it would be wrong: off the trail, during a break, and on the way back.
        stand(at: Self.offTrail, until: "Off the trail", in: app)
        XCTAssertFalse(figure("finish, about", in: app).exists)
        XCTAssertTrue(figure("hiked", in: app).exists)
        stand(at: Self.trail[8], until: "On your route", in: app)
        app.buttons["Way back"].tap()
        XCTAssertTrue(app.buttons["Keep hiking"].waitForExistence(timeout: 5))
        XCTAssertFalse(figure("finish, about", in: app).exists)
        app.buttons["Keep hiking"].tap()
        app.buttons["Pause or end"].tap()
        stand(at: Self.trail[8], until: "Paused", in: app)
        XCTAssertFalse(figure("finish, about", in: app).exists)
        app.buttons["Keep hiking"].tap()
        stand(at: Self.trail[8], until: "On your route", in: app)
        walk(Array(Self.trail[8...]))
        stand(at: Self.trail[11], until: "End of your route", in: app)
        XCTAssertTrue(app.buttons["Walk on"].exists)
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        deleteRoutes(in: app)
    }

    /// The same without the map, for someone who can't see it. Then renamed, shared and deleted.
    func testSaysThatThereAreNoRoutesOnlyOnceTheyAreRead() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        app.launch()
        startClean(in: app)
        app.terminate()
        app.launchArguments = ["-routesWait", "30"]
        app.launch()

        let isWaiting = app.activityIndicators.firstMatch
        let noRoutes = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Build a route on'")).firstMatch
        app.buttons["My hikes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Your routes"].waitForExistence(timeout: 10))
        XCTAssertTrue(isWaiting.exists)
        XCTAssertFalse(noRoutes.exists)

        let nothing = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No Results'")).firstMatch
        app.buttons["Search"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("evening")
        XCTAssertTrue(isWaiting.waitForExistence(timeout: 2))
        XCTAssertFalse(nothing.exists)

        // The 30 seconds, and then the trails have to be joined.
        XCTAssertTrue(nothing.waitForExistence(timeout: 90))
        XCTAssertFalse(isWaiting.exists)
        app.buttons["Close"].firstMatch.tap()
        app.buttons["My hikes"].firstMatch.tap()
        XCTAssertTrue(noRoutes.waitForExistence(timeout: 5))
    }

    func testBuildsARouteFromTheList() throws {
        let app = try appWithTrails()
        app.launch()
        startClean(in: app)
        app.buttons["Build a route"].firstMatch.tap()
        app.buttons["List"].tap()
        let list = app.scrollViews["route-list"]
        XCTAssertTrue(list.staticTexts["Where do you want to hike?"].waitForTheTrails())
        let hike = list.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Norway Ridge Pathway'")).firstMatch
        let field = list.textFields["Trail or park"]
        field.tap()
        field.typeText("norway")
        XCTAssertTrue(hike.waitForExistence(timeout: 5))
        hike.tap()
        XCTAssertTrue(list.staticTexts["Where do you start?"].waitForTheTrails())
        // Another one can be chosen until something is built.
        list.buttons["Another trail"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("norway")
        XCTAssertTrue(hike.waitForExistence(timeout: 5))
        hike.tap()
        XCTAssertTrue(list.staticTexts["Where do you start?"].waitForTheTrails())
        list.buttons.firstMatch.tap()
        XCTAssertTrue(list.staticTexts["Where to?"].waitForExistence(timeout: 5))
        for step in 1...2 {
            list.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["Save route"].waitForExistence(timeout: 5), "step \(step)")
        }
        app.buttons["Start over"].tap()
        XCTAssertTrue(app.buttons["Save route"].waitForNonExistence(timeout: 5))
        list.buttons.firstMatch.tap()
        if list.staticTexts["Where do you start?"].exists { list.buttons.firstMatch.tap() }
        list.buttons.firstMatch.tap()
        save(as: route, suggested: "Norway Ridge Pathway, one way", in: app)

        XCTAssertTrue(app.staticTexts[route].waitForExistence(timeout: 5))
        app.buttons["Share"].tap()
        XCTAssertTrue(app.staticTexts["Share this route"].waitForExistence(timeout: 5))
        app.buttons["Not now"].tap()
        XCTAssertTrue(app.buttons["Not now"].waitForNonExistence(timeout: 5))
        let rename = app.buttons["Rename"]
        scroll(to: rename, in: app)
        rename.tap()
        write("Morning walk", in: app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Morning walk"].waitForExistence(timeout: 5))
        deleteRoutes(in: app)
    }

    // MARK: Steps

    private func button(_ start: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func startBuilding(in app: XCUIApplication) {
        let build = app.buttons["Build a route"].firstMatch
        XCTAssertTrue(build.waitForExistence(timeout: 5))
        scroll(to: build, in: app)
        build.tap()
    }

    /// Taps from the top of the map to its bottom until something is there.
    private func tapTheTrail(in app: XCUIApplication, along x: Double, until isDone: () -> Bool) {
        let map = app.descendants(matching: .any)["build-map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        for y in stride(from: 0.12, to: 0.9, by: 0.06) {
            if isDone() { return }
            map.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
            sleep(1)
        }
        XCTAssertTrue(isDone(), "No trail to tap")
    }

    private func write(_ text: String, in app: XCUIApplication) {
        let field = app.textFields["route-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["Clear the name"].tap()
        field.typeText(text)
    }

    private func save(as name: String, suggested: String, in app: XCUIApplication) {
        app.buttons["Save route"].tap()
        let field = app.textFields["route-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, suggested)
        write(name, in: app)
        app.buttons["Save"].tap()
    }

    /// Without the hikes and routes that a run before left, as when it failed. Only those of these tests.
    private func startClean(in app: XCUIApplication) {
        endAnyHike(in: app)
        deleteRoutes(in: app)
        app.buttons["My hikes"].firstMatch.tap()
        let hike = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS ' in '", route))
            .firstMatch
        for _ in 0..<4 {
            while hike.waitForExistence(timeout: 1) {
                for _ in 0..<3 where !hike.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
                hike.tap()
                XCTAssertTrue(app.buttons["Delete this hike"].waitForExistence(timeout: 5))
                scroll(to: app.buttons["Delete this hike"], in: app)
                app.buttons["Delete this hike"].tap()
                app.buttons["Delete"].tap()
                XCTAssertTrue(app.buttons["Delete this hike"].waitForNonExistence(timeout: 5))
            }
            app.scrollViews.firstMatch.swipeUp()
        }
        app.buttons["Find"].firstMatch.tap()
    }

    private func deleteRoutes(in app: XCUIApplication) {
        app.buttons["My hikes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Your routes"].waitForExistence(timeout: 10))
        // They come once the trails are joined.
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 90))
        for name in [route, "Morning walk"] {
            // A route tells its shape, and a hike its day.
            let row = app.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@ AND NOT label CONTAINS ' in '", name)
            ).firstMatch
            guard row.waitForExistence(timeout: 1) else { continue }
            row.tap()
            let delete = app.buttons["Delete this route"]
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            scroll(to: delete, in: app)
            delete.tap()
            app.buttons["Delete"].tap()
            XCTAssertTrue(app.staticTexts["Your routes"].waitForExistence(timeout: 5))
        }
        app.buttons["Find"].firstMatch.tap()
    }
}
