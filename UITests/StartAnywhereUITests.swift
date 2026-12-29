import XCTest

/// A hike without a trail: it saves where the hiker walks, leads back, and warns of what is closed around them.
@MainActor
final class StartAnywhereUITests: XCTestCase {
    /// Next to the closed bridge over the Black River, 90 m to the west of the closed part and then at it.
    private static let towardsClosed: [Place] = [(45.1162, -84.3795), (45.1162, -84.3785), (45.1162, -84.37765)]

    override func setUp() async throws { continueAfterFailure = false }

    private func end(in app: XCUIApplication) {
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
    }

    func testHikesWithoutATrailFromStartToSaved() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        takeLocationAway(from: app)
        launchToHike(app)
        endAnyHike(in: app)
        deleteHikesWithoutATrail(in: app)
        XCTAssertTrue(app.buttons["start-anywhere"].firstMatch.waitForTheTrails())
        keepPicture(of: app, "Hikes with the start of a hike")
        startAnywhere(in: app, at: Self.onTrail)

        let (status, line) = (app.staticTexts["status"], app.staticTexts["status-line"])
        stand(at: Self.onTrail, until: "Hiking", in: app)
        XCTAssertEqual(line.label, "You’re at the start.")
        XCTAssertFalse(app.buttons["Way back"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["Map of where you have walked and where you are"].exists)
        walk(Array(Self.trail.dropLast(4)))
        XCTAssertEqual(status.label, "Hiking")
        // On the sign that would say nothing more than the numbers.
        XCTAssertTrue((status.value as? String)?.contains(" back, the way you came.") == true)
        for name in ["hiked", "time", "back"] { XCTAssertTrue(figure(name, in: app).exists, name) }
        keepPicture(of: app, "Hiking without a trail")
        // Nobody leaves a trail here.
        stand(at: Self.offTrail, until: "Hiking", in: app)

        // The app is killed mid-hike and goes on where it was.
        app.terminate()
        launchToHike(app)
        stand(at: Self.trail[7], until: "Hiking", in: app)
        // Only who was away for a while can come back.
        for second in 0..<12 {
            place((Self.trail[7].latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.trail[7].longitude))
            sleep(1)
        }
        XCTAssertTrue(app.buttons["Way back"].waitForExistence(timeout: 10))
        app.buttons["Way back"].tap()
        XCTAssertTrue(app.buttons["Keep hiking"].waitForExistence(timeout: 5))
        XCTAssertTrue(line.label.contains(" to the start."), line.label)
        keepPicture(of: app, "The way back without a trail")
        app.buttons["Keep hiking"].tap()

        walk(Self.trail.dropLast(4).reversed())
        stand(at: Self.onTrail, until: "You’re back", in: app)
        app.buttons["Walk on"].tap()
        end(in: app)
        sleep(2)
        keepPicture(of: app, "Saved without a trail")
        app.buttons["Done"].tap()
        let saved = hikesWithoutATrail(in: app)
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
        let count = saved.count
        saved.firstMatch.tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 5))
        app.buttons["Delete this hike"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
        // Its row fades away.
        let isGone = NSPredicate { _, _ in saved.count == count - 1 }
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: isGone, evaluatedWith: nil)], timeout: 5), .completed)
    }

    /// A way through the woods beside the trail becomes a route of the hiker's own, which leads them along it again.
    func testHikesTheSameWayAgain() throws {
        let way: [Place] = [(44.6465, -83.2985), (44.6476, -83.2992), (44.6481, -83.3006)]
        let name = "Through the woods"
        place(way[0])
        let app = try appWithTrails()
        launchToHike(app)
        endAnyHike(in: app)
        deleteRoute(name, in: app)
        go(to: "hikes", in: app)
        startAnywhere(in: app, at: way[0])
        stand(at: way[0], until: "Hiking", in: app)
        walk(way)
        end(in: app)
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save as a route'")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 90))
        keepPicture(of: app, "A hike to save as a route")
        save.tap()
        let field = app.textFields["route-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        XCTAssertTrue((field.value as? String)?.hasPrefix("Hike near ") == true, "\(field.value ?? "")")
        keepPicture(of: app, "The name of a route from a hike")
        app.buttons["Clear the name"].tap()
        field.typeText(name)
        app.buttons["Save"].tap()

        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open your route'")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertTrue(open.label.contains(name), open.label)
        keepPicture(of: app, "A hike that was saved as a route")
        open.tap()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5))
        XCTAssertTrue(notice("Closures unknown", in: app).exists)
        XCTAssertTrue(notice("Your own way", in: app).exists)
        XCTAssertFalse(app.buttons["Change the route"].exists)
        keepPicture(of: app, "A route from a hike")
        // Its line can show where someone lives, so it doesn't go right away.
        app.buttons["Share"].tap()
        let warning = NSPredicate(format: "label CONTAINS 'where you walked' AND label CONTAINS 'your home'")
        XCTAssertTrue(app.staticTexts.matching(warning).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Share the file"].exists)
        keepPicture(of: app, "Share a route from a hike")
        app.buttons["Not now"].tap()
        XCTAssertTrue(app.buttons["Not now"].waitForNonExistence(timeout: 5))

        // The map of that region may not be on this iPhone.
        app.buttons["Start hike"].firstMatch.tap()
        let without = app.buttons["Start without it"]
        if without.waitForExistence(timeout: 5) { without.tap() }
        answerBeforeAHike(in: app, at: way[2])
        let line = app.staticTexts["status-line"]
        stand(at: way[2], until: "On your route", in: app)
        walk([way[2], way[1]])
        XCTAssertEqual(app.staticTexts["status"].label, "On your route")
        keepPicture(of: app, "On a route from a hike")
        // It goes on after the app was closed.
        app.terminate()
        launchToHike(app)
        stand(at: way[1], until: "On your route", in: app)
        walk([way[1], (44.6476, -83.2982)])
        stand(at: (44.6476, -83.2982), until: "Off your route", in: app)
        XCTAssertTrue(line.label.hasPrefix("Your route is "), line.label)
        keepPicture(of: app, "Off a route from a hike")
        end(in: app)
        app.buttons["Done"].tap()
        deleteRoute(name, in: app)
        // The hike that it was made of is still there.
        go(to: "hikes", in: app)
        XCTAssertTrue(hikesWithoutATrail(in: app).firstMatch.waitForExistence(timeout: 5))
        deleteHikesWithoutATrail(in: app)
    }

    private func hikesWithoutATrail(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hike near '"))
    }

    /// Also those of a run that failed. The list only knows the rows in sight, so with many of them nothing could be counted.
    private func deleteHikesWithoutATrail(in app: XCUIApplication) {
        go(to: "hikes", in: app)
        let hike = hikesWithoutATrail(in: app).firstMatch
        for _ in 0..<30 where hike.waitForExistence(timeout: 2) {
            hike.tap()
            XCTAssertTrue(app.buttons["Delete this hike"].waitForExistence(timeout: 5))
            app.buttons["Delete this hike"].tap()
            let (delete, here) = (app.buttons["Delete"], app.buttons["Delete only here"])
            if delete.waitForExistence(timeout: 2) { delete.tap() } else { here.tap() }
            XCTAssertTrue(app.buttons["Delete this hike"].waitForNonExistence(timeout: 5))
            sleep(1)
        }
    }

    private func deleteRoute(_ name: String, in app: XCUIApplication) {
        go(to: "plan", in: app)
        XCTAssertTrue(app.staticTexts["Favorites"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 90))
        // A route tells its shape, and a hike its day.
        let row = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND NOT label CONTAINS ' in '", name)
        ).firstMatch
        guard row.waitForExistence(timeout: 1) else { return }
        row.tap()
        let delete = app.buttons["Delete this route"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        scroll(to: delete, in: app)
        delete.tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Your routes"].waitForExistence(timeout: 5))
    }

    /// From Find, where no trail has that name, to a part of another trail that is closed.
    func testWarnsOfAClosedPartWithoutATrail() throws {
        place(Self.towardsClosed[0])
        let app = try appWithTrails()
        launchToHike(app)
        endAnyHike(in: app)
        letItKnowWhere(app, at: Self.towardsClosed[0])
        search(for: "zzzz", in: app)
        XCTAssertTrue(
            app.staticTexts["No trail by that name. Try only a part of the name, or the place."].waitForTheTrails())
        app.buttons["Start a hike without a trail"].firstMatch.tap()
        // The map of that region may not be on this iPhone.
        let without = app.buttons["Start without it"]
        if without.waitForExistence(timeout: 5) { without.tap() }
        answerBeforeAHike(in: app, at: Self.towardsClosed[0])
        stand(at: Self.towardsClosed[0], until: "Hiking", in: app)
        walk(Array(Self.towardsClosed.prefix(2)))
        walk(Array(Self.towardsClosed.suffix(2)), speed: 1.5)
        stand(at: Self.towardsClosed[2], until: "Closed part nearby", in: app)
        let line = app.staticTexts["status-line"].label
        XCTAssertTrue(line.hasPrefix("Stay off it, and follow posted signs. Closed part "), line)
        keepPicture(of: app, "Near a closed part without a trail")
        stand(at: (45.1162, -84.37712), until: "This part is closed", in: app)
        keepPicture(of: app, "On a closed part without a trail")
        end(in: app)
    }
}
