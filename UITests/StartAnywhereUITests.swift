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
        go(to: "hikes", in: app)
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
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hike near '"))
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
        let count = saved.count
        saved.firstMatch.tap()
        XCTAssertTrue(app.buttons["Share GPX"].waitForExistence(timeout: 5))
        app.buttons["Delete this hike"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
        XCTAssertEqual(saved.count, count - 1)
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
