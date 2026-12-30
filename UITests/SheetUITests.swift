import XCTest

/// The frame of the app: one map, the sheet over it, the bar, and Find on them.
@MainActor
final class SheetUITests: XCTestCase {
    /// The parking of the Cedar Run Nature Trail.
    private static let parking: Place = (44.646303, -83.296375)

    override func setUp() async throws { continueAfterFailure = false }

    private func launched(
        at place: Place? = nil, daysOld: Double = 0, arguments: [String] = []
    ) throws -> XCUIApplication {
        if let place { self.place(place) }
        let app = try appWithTrails(daysOld: daysOld)
        app.launchArguments += arguments
        allowWhatIsAsked()
        app.launch()
        endAnyHike(in: app)
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        go(to: "find", in: app)
        return app
    }

    private func height(in app: XCUIApplication) -> String? { sheet(in: app).value as? String }

    private func drag(in app: XCUIApplication, from: Double, to: Double, at x: Double = 0.5) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: from)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: to)),
            withVelocity: .default, thenHoldForDuration: 0.3)
        sleep(1)
    }

    /// On an iPhone with a small status bar the handle was so near the top that iOS took the pull for Notification Center.
    func testTheHandleBringsTheSheetDown() throws {
        let app = try launched()
        pullUp(in: app)
        raiseTheSheet(in: app)
        XCTAssertGreaterThan(sheet(in: app).frame.midY, 40)
        lowerTheSheet(in: app)
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.isHittable)
    }

    func testTheSheetFollowsTheFinger() throws {
        let app = try launched()
        XCTAssertFalse(sheet(in: app).exists)
        XCTAssertFalse(app.textFields["search"].exists)
        pullUp(in: app)
        XCTAssertEqual(height(in: app), "Half")
        let half = sheet(in: app).frame.minY
        XCTAssertEqual(half, app.frame.height * 0.44, accuracy: 12)

        showAllOfMichigan(in: app)

        // A finger on the list pulls the sheet up, and goes on with the list from there.
        let heading = app.staticTexts["found"].firstMatch
        let start = heading.frame.minY
        drag(in: app, from: 0.75, to: 0.12)
        XCTAssertEqual(height(in: app), "Tall")
        let tall = sheet(in: app).frame.minY
        XCTAssertLessThan(tall, app.frame.height * 0.1)
        if heading.exists { XCTAssertLessThan(heading.frame.minY, start - (half - tall) - 20) }

        // Back the same way: the list first, and then the sheet.
        for _ in 0..<4 where height(in: app) == "Tall" { drag(in: app, from: 0.3, to: 0.7) }
        XCTAssertEqual(height(in: app), "Half")
        XCTAssertTrue(app.textFields["search"].isHittable)
        drag(in: app, from: 0.6, to: 0.97)
        XCTAssertFalse(sheet(in: app).exists)
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.label.hasPrefix("Find a trail, "))
    }

    /// Everything works without dragging.
    func testTheHandleWorksWithTapsToo() throws {
        let app = try launched()
        app.buttons["tab-find"].firstMatch.tap()
        XCTAssertTrue(sheet(in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(height(in: app), "Half")
        sheet(in: app).tap()
        XCTAssertTrue(sheet(in: app).wait(for: \.isTall, toEqual: true, timeout: 5))
        sheet(in: app).tap()
        XCTAssertTrue(sheet(in: app).waitForNonExistence(timeout: 5))
    }

    func testAPageOfATrailHasNoBarAndCloses() throws {
        let app = try launched()
        open("Norway Ridge Pathway", in: app)
        sleep(1)
        XCTAssertFalse(app.buttons["tab-find"].exists)
        XCTAssertTrue(app.buttons["Start hike"].isHittable)
        let directions = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Directions to the '")).firstMatch
        XCTAssertTrue(directions.isHittable)
        // At its lowest there are the name, the numbers and the buttons.
        drag(in: app, from: 0.4, to: 0.9)
        XCTAssertEqual(height(in: app), "Low")
        XCTAssertTrue(app.buttons["Start hike"].isHittable)
        XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.textFields["search"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["search"].value as? String, "Norway Ridge Pathway")
    }

    /// Also when its name and numbers are higher than the screen, the way back stays in sight.
    func testAPageWithTheLargestTextStaysInSight() throws {
        let app = try appWithTrails()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        allowWhatIsAsked()
        app.launch()
        endAnyHike(in: app)
        open("Norway Ridge Pathway", in: app)
        sleep(1)
        XCTAssertEqual(height(in: app), "Tall")
        for _ in 0..<3 where height(in: app) != "Low" {
            sheet(in: app).tap()
            sleep(1)
        }
        XCTAssertEqual(height(in: app), "Low")
        XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable)
        XCTAssertLessThan(app.buttons["Close"].firstMatch.frame.maxY, app.buttons["Start hike"].frame.minY)
    }

    func testATapOnTheBareMapPutsTheRestAway() throws {
        let app = try launched()
        // Else the map begins around the hiker when an earlier test has told where that is.
        showAllOfMichigan(in: app)
        lowerTheSheet(in: app)
        // In Lake Huron, where no trail is.
        let water = CGVector(dx: 0.93, dy: 0.4)
        XCTAssertTrue(app.buttons["Compass"].firstMatch.isHittable)
        app.coordinate(withNormalizedOffset: water).tap()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Compass"].firstMatch.waitForNonExistence(timeout: 5))
        // The way back to the hiker stays there, and whose map it is.
        XCTAssertTrue(app.buttons["Go to where you are"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["© OpenStreetMap contributors. More about the map"].exists)
        app.coordinate(withNormalizedOffset: water).tap()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Compass"].firstMatch.exists)
    }

    /// Whatever the map shows, and also while nothing else is on it.
    func testTheWayBackToYouIsAlwaysOnTheMap() throws {
        let app = try launched(at: Self.parking)
        letItKnowWhere(app, at: Self.parking)
        lowerTheSheet(in: app)
        let toMe = app.buttons["Go to where you are"].firstMatch
        func isWithMe(_ isThere: Bool, _ when: String) {
            let place = NSPredicate(format: "value \(isThere ? "==" : "!=") 'In the middle'")
            expectation(for: place, evaluatedWith: toMe)
            waitForExpectations(timeout: 10)
            XCTAssertTrue(toMe.isHittable, when)
        }
        toMe.tap()
        isWithMe(true, "Around them")
        keepPicture(of: app, "The way back to you, in the middle")
        let place = toMe.frame

        // A little to the side, where they are still on the map, and out of sight.
        drag(in: app, from: 0.45, to: 0.35)
        isWithMe(false, "A little to the side")
        XCTAssertEqual(toMe.frame, place)
        toMe.tap()
        isWithMe(true, "Back from the side")
        showAllOfMichigan(in: app)
        lowerTheSheet(in: app)
        isWithMe(false, "All of Michigan")
        toMe.tap()
        isWithMe(true, "Back from all of Michigan")

        // It stays while a tap on the bare map puts the rest away.
        drag(in: app, from: 0.4, to: 0.7)
        let compass = app.buttons["Compass"].firstMatch
        for y in [0.3, 0.4, 0.5, 0.6] where compass.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: y)).tap()
            sleep(2)
            // A trail was there.
            if compass.exists, !app.buttons["tab-find"].firstMatch.exists { closePages(in: app) }
        }
        XCTAssertFalse(compass.exists)
        keepPicture(of: app, "Only the map, and the way back to you")
        XCTAssertEqual(toMe.frame, place)
        toMe.tap()
        isWithMe(true, "Back with nothing else on the map")
    }

    /// From far out a finger covers many trails, so the first tap only looks closer. The ones after it open one.
    func testATapOnATrailFromFarOutLooksCloser() throws {
        let app = try launched()
        showAllOfMichigan(in: app)
        lowerTheSheet(in: app)
        let find = app.buttons["tab-find"].firstMatch
        func count() -> Int { Int(find.label.components(separatedBy: " on this map")[0].filter(\.isNumber)) ?? 0 }
        let all = count()
        XCTAssertGreaterThan(all, 100, find.label)
        // The middle of the Lower Peninsula has a trail within reach of nearly every tap.
        for y in stride(from: 0.4, through: 0.7, by: 0.04) where count() == all {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: y)).tap()
            sleep(2)
            // It was the bare map: the next tap brings the bar back.
            if !find.exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: y)).tap()
                XCTAssertTrue(find.waitForExistence(timeout: 5))
            }
        }
        XCTAssertTrue(0 < count() && count() < all, find.label)
        XCTAssertFalse(app.buttons["Start hike"].exists)
        keepPicture(of: app, "Closer after a tap from far out")
    }

    /// In the middle of a long trail, whose mark is miles away.
    func testCountsATrailWhereverItsLineIs() throws {
        let bridge: Place = (45.1162, -84.3775)
        let app = try launched(at: bridge)
        letItKnowWhere(app, at: bridge)
        let isThere = NSPredicate(format: "label CONTAINS ' on this map' AND NOT (label CONTAINS 'None')")
        let find = app.buttons["tab-find"].firstMatch
        sleep(3)
        app.pinch(withScale: 2, velocity: 2)
        sleep(3)
        wait(for: [XCTNSPredicateExpectation(predicate: isThere, object: find)], timeout: 20)
        keepPicture(of: app, "On a long trail, from close up")
    }

    func testSearchesAllOfMichigan() throws {
        let app = try launched()
        search(for: "tahquamenon", in: app)
        // The key "search" only takes the keyboard away.
        app.typeText("\n")
        let heading = app.staticTexts["found"].firstMatch
        let isFound = NSPredicate(format: "label ENDSWITH 'in Michigan'")
        wait(for: [XCTNSPredicateExpectation(predicate: isFound, object: heading)], timeout: 20)
        let rows = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'tahquamenon'"))
        XCTAssertTrue(rows.firstMatch.exists)
        // The bar says so too while the sheet is down.
        app.buttons["tab-find"].firstMatch.tap()
        XCTAssertTrue(sheet(in: app).waitForNonExistence(timeout: 5))
        let find = app.buttons["tab-find"].firstMatch
        XCTAssertTrue(find.label.contains("“tahquamenon”") && find.label.contains("in Michigan"), find.label)

        search(for: "qqqq", in: app)
        XCTAssertTrue(
            app.staticTexts["No trail by that name. Try only a part of the name, or the place."].waitForTheTrails())
        app.buttons["Clear"].tap()
        let isMap = NSPredicate(format: "label ENDSWITH 'on this map'")
        wait(for: [XCTNSPredicateExpectation(predicate: isMap, object: heading)], timeout: 10)
    }

    func testFiltersWhatIsOnTheMap() throws {
        let app = try launched()
        showAllOfMichigan(in: app)
        XCTAssertEqual(height(in: app), "Half")
        let heading = app.staticTexts["found"].firstMatch
        func count() -> Int { Int(heading.label.filter(\.isNumber)) ?? 0 }
        let all = count()
        XCTAssertGreaterThan(all, 0)
        let (short, loops) = (app.buttons["Under 2 hours"].firstMatch, app.buttons["Loops"].firstMatch)
        short.tap()
        XCTAssertTrue(short.wait(for: \.isSelected, toEqual: true, timeout: 5))
        sleep(1)
        let some = count()
        XCTAssertTrue(0 < some && some < all, "\(some) of \(all)")
        // Several can be on.
        loops.tap()
        sleep(1)
        XCTAssertTrue(short.isSelected && loops.isSelected)
        let both = count()
        XCTAssertTrue(0 < both && both < some, "\(both) of \(some)")
        let rows = app.scrollViews.buttons.matching(
            NSPredicate(format: "label CONTAINS 'mi,' AND label CONTAINS 'About '")
        ).allElementsBoundByIndex
        XCTAssertFalse(rows.isEmpty)
        // They come back to where they began, on a loop or around a whole trail system.
        for row in rows {
            XCTAssertTrue(row.label.contains(", Loop") || row.label.contains(", Around the outside"), row.label)
        }
        drag(in: app, from: 0.6, to: 0.97)
        let find = app.buttons["tab-find"].firstMatch
        XCTAssertTrue(find.label.hasSuffix("Under 2 hours, Loops"), find.label)

        pullUp(in: app)
        short.tap()
        loops.tap()
        XCTAssertTrue(loops.wait(for: \.isSelected, toEqual: false, timeout: 5))
        sleep(1)
        XCTAssertFalse(short.isSelected)
        XCTAssertEqual(count(), all)
    }

    func testGivesATrailAStar() throws {
        let app = try launched()
        open("Norway Ridge Pathway", in: app)
        let star = app.buttons["Favorite"].firstMatch
        // It can have one from a run that failed.
        if !star.isSelected { star.tap() }
        XCTAssertTrue(star.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["tab-plan"].firstMatch.waitForExistence(timeout: 20))
        go(to: "plan", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Norway Ridge Pathway'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        for _ in 0..<4 where !row.isHittable || row.frame.maxY > app.frame.height * 0.85 {
            drag(in: app, from: 0.7, to: 0.4)
        }
        row.tap()
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        star.tap()
        XCTAssertTrue(star.wait(for: \.isSelected, toEqual: false, timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    func testStartsAtATrailhead() throws {
        let app = try launched(at: Self.parking)
        letItKnowWhere(app, at: Self.parking)
        let start = app.buttons["Start Cedar Run Nature Trail"].firstMatch
        XCTAssertTrue(start.waitForTheTrails())
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'You’re at the start'")).firstMatch.exists)
        keepPicture(of: app, "At a trailhead")
        // Only with the sheet down.
        pullUp(in: app)
        XCTAssertFalse(start.exists)
        drag(in: app, from: 0.6, to: 0.97)
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 3) { app.buttons["Allow and start"].tap() }
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 15))
        endAnyHike(in: app)
    }

    /// "Start" was for that moment. Whoever goes back, and later only reads about the trail, starts nothing.
    func testLeavingThePageOfTheTrailheadStartsNothing() throws {
        let app = try launched(at: Self.parking, arguments: ["-trailWait", "8"])
        letItKnowWhere(app, at: Self.parking)
        let start = app.buttons["Start Cedar Run Nature Trail"].firstMatch
        XCTAssertTrue(start.waitForTheTrails())
        start.tap()
        let ready = app.buttons["Start hike"]
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        XCTAssertFalse(ready.isEnabled, "All of the trail was there too soon for this test")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 5))
        open("Cedar Run Nature Trail", in: app)
        XCTAssertTrue(ready.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        sleep(3)
        XCTAssertFalse(app.staticTexts["status"].exists || app.buttons["Allow and start"].exists)
        XCTAssertTrue(ready.exists && ready.isEnabled)
    }

    /// Someone who has to read something first gets no "Start".
    func testAtATrailheadOldClosuresAreReadFirst() throws {
        let app = try launched(at: Self.parking, daysOld: 10)
        letItKnowWhere(app, at: Self.parking)
        let look = app.buttons["Look at Cedar Run Nature Trail"].firstMatch
        XCTAssertTrue(look.waitForTheTrails())
        XCTAssertFalse(app.buttons["Start Cedar Run Nature Trail"].exists)
        look.tap()
        XCTAssertTrue(notice("Closures are old", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["status"].exists)
    }

    /// With the sheet down, the bar and what is on the map leave the map free.
    func testTheMapStaysClear() throws {
        let app = try launched()
        let things = [
            app.descendants(matching: .any)["bar"].firstMatch, app.descendants(matching: .any)["scale"].firstMatch,
        ].filter(\.exists)
        XCTAssertEqual(things.count, 2)
        // A circle of 40 points can be seen of each button. The rest of its frame is only for the finger.
        let circles = ["Compass", "Kind of map, and rain", "Go to where you are"].map { app.buttons[$0].firstMatch }
            .filter(\.exists)
        XCTAssertGreaterThanOrEqual(circles.count, 2)
        let covered =
            things.map { $0.frame.width * $0.frame.height }.reduce(0, +) + Double(circles.count) * 20 * 20 * .pi
        XCTAssertLessThan(covered / (app.frame.width * app.frame.height), 0.1)
    }
}

extension XCUIElement {
    fileprivate var isTall: Bool { value as? String == "Tall" }
}
