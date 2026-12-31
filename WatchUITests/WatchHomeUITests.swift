import XCTest

/// What a hiker sees before a hike without scrolling: on the first page, and on that of a trail or a route.
@MainActor
final class WatchHomeUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    /// In the middle of the state, far from the route.
    private static let farAway: Place = (43.6, -84.77)

    private func open(
        at place: Place, largeText: Bool = false, trails: [String] = ["norway-ridge-pathway"],
        route: String = "New Schoolhouse Loop"
    ) throws -> XCUIApplication {
        endAnyHike(launch())
        let edition = try TestEdition()
        let own = try TestOwnList(trails: trails, starred: [(route, Self.trail)], walked: [])
        addTeardownBlock { @MainActor in
            edition.remove()
            own.remove()
        }
        self.place(place)
        let app = launch(largeText: largeText, with: edition, and: own.use)
        XCTAssertTrue(
            app.buttons["start-anywhere"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        sleep(4)
        return app
    }

    /// Whether all of it is on the first screen, so that nobody has to scroll to it.
    private func isInSight(_ button: XCUIElement, _ app: XCUIApplication) -> Bool {
        button.exists && app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(button.frame)
    }

    func testStartAndMapComeFirst() throws { try readTheFirstPage() }
    func testStartAndMapComeFirstWithLargeText() throws { try readTheFirstPage(largeText: true) }

    private func readTheFirstPage(largeText: Bool = false) throws {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        let app = try open(at: Self.farAway, largeText: largeText)
        picture("home")
        let (start, map) = (app.buttons["start-anywhere"].firstMatch, app.buttons["open-map"].firstMatch)
        XCTAssertTrue(isInSight(start, app) && isInSight(map, app))
        // The next below them. A list makes a row only when it comes in sight.
        let heading = app.descendants(matching: .any)["Favorites"].firstMatch
        XCTAssertTrue(heading.exists && heading.frame.minY > map.frame.midY, app.debugDescription)
        let favorite = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'New Schoolhouse Loop'"))
        reach(favorite, in: app)
        picture("home-2")
        app.swipeUp(velocity: .slow)
        sleep(2)
        picture("home-3")
    }

    func testAPickedHikeStartsWithoutScrolling() throws { try pick() }
    func testAPickedHikeStartsWithoutScrollingWithLargeText() throws { try pick(largeText: true) }

    private func pick(largeText: Bool = false) throws {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        let app = try open(at: Self.farAway, largeText: largeText)
        for (name, shown) in [("New Schoolhouse Loop", "route"), ("Norway Ridge Pathway", "trail")] {
            reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)), in: app).tap()
            let start = app.buttons["Start hike"].firstMatch
            XCTAssertTrue(start.waitForExistence(timeout: 15), app.debugDescription)
            sleep(2)
            picture(shown)
            XCTAssertTrue(isInSight(start, app), "\(start.frame)")
            // So is the way there, next to it.
            let way = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Directions to'")).firstMatch
            XCTAssertTrue(isInSight(way, app) && way.frame.minX >= start.frame.maxX, app.debugDescription)
            for page in 2...3 {
                app.swipeUp(velocity: .slow)
                sleep(1)
                picture("\(shown)-\(page)")
            }
            app.navigationBars.buttons.firstMatch.tap()
            sleep(2)
        }
    }

    func testLongNamesLeaveRoomForTheButton() throws { try pickLongNames() }
    func testLongNamesLeaveRoomForTheButtonWithLargeText() throws { try pickLongNames(largeText: true) }

    /// The longest names there are, of trails where the most has to be said.
    private func pickLongNames(largeText: Bool = false) throws {
        let route = "Around the Schoolhouse, along the ridge and back past the old mill"
        let trails = [
            "leegrande-ranch-hunter-walking-trails-gem-15-straits",
            "baker-woodlot-and-rachana-rajendra-neotropical-migrant-bird-sanctuary-trails",
            "north-country-trail-western-upper-peninsula", "presque-isle-harbor-trail-8",
        ]
        let app = try open(at: Self.farAway, largeText: largeText, trails: trails, route: route)
        for (i, name) in [route, "LeeGrande Ranch", "Baker Woodlot", "North Country Trail", "Trail 8:"].enumerated() {
            reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)), in: app).tap()
            let main = app.buttons.matching(NSPredicate(format: "label IN {'Start hike', 'Find another trail'}"))
                .firstMatch
            XCTAssertTrue(main.waitForExistence(timeout: 15), app.debugDescription)
            sleep(2)
            picture("long-\(i + 1)\(largeText ? "-large" : "")")
            XCTAssertTrue(isInSight(main, app), "\(name): \(main.frame)")
            app.navigationBars.buttons.firstMatch.tap()
            sleep(2)
        }
    }

    func testStoppingAHikeThatHardlyBegan() { stop() }
    func testStoppingAHikeThatHardlyBeganWithLargeText() { stop(largeText: true) }

    private func stop(largeText: Bool = false) {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        endAnyHike(launch())
        place(Self.farAway)
        let app = launch(largeText: largeText)
        reach(app.buttons.matching(identifier: "start-anywhere"), in: app).tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 6) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.farAway) { face(app).exists }
        sleep(3)
        picture("hike")
        openButtons(app)
        picture("buttons")
        tap("End", in: app)
        // A hike has to be some way under way before anything of it is worth a question.
        let title = app.staticTexts["Too short to save"]
        if !title.waitForExistence(timeout: 3) { tap("End and save", in: app) }
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
        picture("stop")
        for name in ["Keep hiking", "End hike"] {
            let button = app.buttons.matching(identifier: name).allElementsBoundByIndex.first { $0.isHittable }
            XCTAssertTrue(button.map { isInSight($0, app) } ?? false, "\(name): \(app.debugDescription)")
        }
        endAnyHike(app)
        XCTAssertTrue(app.buttons["start-anywhere"].firstMatch.waitForExistence(timeout: 10))
    }
}
