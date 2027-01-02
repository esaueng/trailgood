import XCTest

/// All of Michigan: the trails are there from the first start, and the map of a region comes when the hiker asks for it.
@MainActor
final class RegionsUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testTheFirstStartGoesStraightToTheTrails() throws {
        let app = try edition { $0.maps = [] }.app()
        // Another test can have allowed it. On a first start, nobody has, and nothing may ask.
        takeLocationAway(from: app)
        app.launch()
        // All of the state is on the map.
        let find = app.buttons["tab-find"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 20))
        let says = find.wait(for: \.saysHowMany, toEqual: true, timeout: 10)
        XCTAssertTrue(says, find.label)
        XCTAssertGreaterThan(Int(find.label.filter(\.isNumber)) ?? 0, 2000, find.label)
        pullUp(in: app)
        XCTAssertTrue(text("Closures read on", in: app).exists)
        XCTAssertEqual(app.sheets.count + app.alerts.count, 0)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        // From one end of the state to the other.
        for hike in ["Tahquamenon Falls Foot Trail", "Norway Ridge Pathway"] {
            open(hike, in: app)
            XCTAssertTrue(app.staticTexts["The map isn’t on this iPhone yet."].waitForExistence(timeout: 5))
            closePages(in: app)
        }
    }

    func testGetsAMap() throws {
        let edition = try edition {
            $0.maps = []
            // All pieces come at the same time, so this is how long the whole map takes. On a busy Mac a tap needs seconds.
            $0.pause = 8000
        }
        try edition.set("cellular", true)
        let app = edition.app()
        app.launch()
        open("Norway Ridge Pathway", in: app)
        let get = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Get the map, ' AND label ENDSWITH 'MB'"))
            .firstMatch
        XCTAssertTrue(get.waitForExistence(timeout: 5))
        // Late in the day the page warns of the dark above it.
        scroll(to: get, in: app)
        get.tap()

        // Never over cellular by itself.
        let progress = app.descendants(matching: .any)["map-progress"].firstMatch
        wait(for: progress, toSay: "Waiting for Wi\u{2011}Fi")
        scroll(to: app.buttons["Use cellular now"], in: app)
        app.buttons["Use cellular now"].tap()
        wait(for: progress, toSay: "Getting the map")
        app.buttons["Pause"].tap()
        wait(for: progress, toSay: "Paused")
        app.buttons["Go on"].tap()
        try edition.set("cellular", false)
        try edition.set("offline", true)
        wait(for: progress, toSay: "Waiting for a connection")
        // It goes on by itself, and then the page has its map and says no more about it.
        try edition.set("offline", false)
        XCTAssertTrue(app.otherElements["missing-map"].waitForNonExistence(timeout: 60))
        XCTAssertFalse(app.staticTexts["The map isn’t on this iPhone yet."].exists)
        XCTAssertTrue(app.buttons["Start hike"].exists)

        // It stays, also with no connection.
        app.terminate()
        try edition.set("offline", true)
        app.launch()
        open("Norway Ridge Pathway", in: app)
        XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["The map isn’t on this iPhone yet."].exists)
    }

    func testCancelsAMap() throws {
        let app = try launched {
            $0.maps = []
            $0.pause = 3000
        }
        openMaps(in: app)
        showTheRegions(in: app)
        let region = region(TestEdition.northeast, in: app)
        let (get, cancel) = (button("Get, ", in: region), button("Cancel, ", in: region))
        scroll(to: get, in: app)
        get.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(get.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["map-space"].label.hasPrefix("No map on this iPhone yet."))
    }

    /// So that the one for today is there first, and not a half of each.
    func testMapsComeOneAfterTheOther() throws {
        let app = try launched {
            $0.maps = []
            $0.pause = 60_000
        }
        openMaps(in: app)
        showTheRegions(in: app)
        let (first, second) = (region(TestEdition.northeast, in: app), region(TestEdition.straits, in: app))
        for region in [first, second] {
            scroll(to: button("Get, ", in: region), in: app)
            button("Get, ", in: region).tap()
            XCTAssertTrue(button("Cancel, ", in: region).waitForExistence(timeout: 5))
        }
        let waiting = NSPredicate(format: "label ENDSWITH ', Waiting'")
        XCTAssertTrue(second.buttons.matching(waiting).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(first.buttons.matching(waiting).firstMatch.exists)
        // Its turn comes when the other is out of the way.
        button("Cancel, ", in: first).tap()
        XCTAssertTrue(second.buttons.matching(waiting).firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertTrue(button("Cancel, ", in: second).exists)
    }

    func testPicksARegionOnTheMap() throws {
        place(Self.awayFromTrails)
        let app = try launched()
        openMaps(in: app)
        XCTAssertNotEqual(sheet(in: app).value as? String, "Tall")
        let card = app.descendants(matching: .any)["picked-region"].firstMatch
        let isPicked = { (name: String) in
            card.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        // From the list, the map and the card are in sight again.
        showTheRegions(in: app)
        let straits = button("Straits and Little Traverse Bay", in: region(TestEdition.straits, in: app))
        scroll(to: straits, in: app)
        straits.tap()
        XCTAssertTrue(isPicked("Straits and Little Traverse Bay").waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertNotEqual(sheet(in: app).value as? String, "Tall")
        XCTAssertTrue(button("Get the map, ", in: card).isHittable)
        // The south of the state is the lower right of the map over the sheet.
        let top = sheet(in: app).frame.minY / app.frame.height
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: top * 0.8)).tap()
        XCTAssertTrue(isPicked("Straits and Little Traverse Bay").waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.exists)
    }

    /// Who looks closer than the rough map goes gets the map for there in one tap, without leaving Find.
    func testOffersTheMapWhereItIsMissing() throws {
        place(Self.awayFromTrails)
        let app = try launched {
            $0.maps = []
            $0.pause = 6000
        }
        allowWhatIsAsked()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        go(to: "find", in: app)
        let offer = app.descendants(matching: .any)["map-offer"].firstMatch
        lookCloser(at: Self.awayFromTrails, in: app)
        XCTAssertTrue(button("Rough map only", in: offer).exists)
        // It covers no list.
        pullUp(in: app)
        XCTAssertFalse(offer.exists)
        lowerTheSheet(in: app)
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        // Its name leads to all maps, with this one picked.
        button("Rough map only", in: offer).tap()
        XCTAssertTrue(app.staticTexts["map-space"].waitForExistence(timeout: 5))
        let card = app.descendants(matching: .any)["picked-region"].firstMatch
        XCTAssertTrue(button("Get the map, ", in: card).waitForExistence(timeout: 5))
        XCTAssertTrue(
            card.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Northeast Michigan'")).firstMatch.exists)
        closePages(in: app)
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        button("Get the map of Northeast Michigan", in: offer).tap()
        XCTAssertTrue(button("Getting the map", in: offer).waitForExistence(timeout: 10))
        XCTAssertTrue(offer.waitForNonExistence(timeout: 60))
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.isSelected)
    }

    /// Also a long one, on the narrow strip beside the button, up to the largest text that the strip takes.
    func testTheNameOfARegionIsNeverCut() throws {
        let lakeshore: Place = (44.8106, -86.0601)
        place(lakeshore)
        for size in ["L", "XL"] {
            let app = try edition { $0.maps = [] }.app()
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
            app.launch()
            allowWhatIsAsked()
            XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
            go(to: "find", in: app)
            lookCloser(at: lakeshore, in: app)
            let offer = app.descendants(matching: .any)["map-offer"].firstMatch
            XCTAssertTrue(button("Rough map only, Grand Traverse and Sleeping Bear", in: offer).exists)
            let picture = XCTAttachment(screenshot: app.screenshot())
            (picture.name, picture.lifetime) = ("offer-\(size)", .keepAlways)
            add(picture)
            try app.performAccessibilityAudit(for: .textClipped) { issue in
                issue.element.map { !offer.frame.contains($0.frame) } ?? true
            }
            app.terminate()
        }
    }

    func testStartsAHikeWithoutItsMap() throws {
        place(Self.onTrail)
        let app = try launched { $0.maps = [] }
        allowWhatIsAsked()
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        // It says once what is missing, and then the hike is like any other.
        startHike(in: app, withoutItsMap: true)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        endAnyHike(in: app)
    }

    func testSaysThatClosuresAreOld() throws {
        let edition = try edition(daysOld: 10)
        try edition.set("offline", true)
        let app = edition.app()
        app.launch()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        pullUp(in: app)
        XCTAssertTrue(app.staticTexts["Closures are old"].waitForExistence(timeout: 5))
        // At half the height the bar covers it.
        showTheList(in: app)
        app.buttons["Look for new ones"].tap()
        XCTAssertTrue(text("There’s no connection right now.", in: app).waitForExistence(timeout: 5))
        // The data can be late too.
        try edition.set("offline", false)
        app.buttons["Look for new ones"].tap()
        XCTAssertTrue(app.staticTexts["These are the newest there are."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Closures are old"].exists)

        // At the trail, where no closure is listed, it says so too, and once more before the start.
        open("Norway Ridge Pathway", in: app)
        XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
        XCTAssertTrue(notice("Closures are old", in: app).exists)
        XCTAssertFalse(notice("No closure listed", in: app).exists)
        app.buttons["Start hike"].tap()
        // It looks first where the hiker is.
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["status"].exists)
    }

    func testClosuresRenewThemselvesOnOpening() throws {
        let edition = try edition(daysOld: 0, daysOldInApp: 10)
        try edition.set("offline", true)
        let app = edition.app()
        app.launch()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        pullUp(in: app)
        XCTAssertTrue(app.staticTexts["Closures are old"].waitForExistence(timeout: 5))
        app.terminate()
        try edition.set("offline", false)
        app.launch()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        pullUp(in: app)
        XCTAssertTrue(text("Closures read on", in: app).waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Closures are old"].exists)
    }

    /// The server has a newer map than the trails on the iPhone know of. The newer trails come with it by themselves, and
    /// every screen has to show their closures.
    func testAMapThatBringsNewerClosuresShowsThem() throws {
        let edition = try TestEdition(daysOld: 0, daysOldInApp: 10, replacedMap: TestEdition.straits)
        addTeardownBlock { @MainActor in edition.remove() }
        try edition.set("offline", true)
        let app = edition.app()
        app.launch()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        pullUp(in: app)
        XCTAssertTrue(app.staticTexts["Closures are old"].waitForExistence(timeout: 5))
        open("Shingle Mill Pathway", in: app)
        let get = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Get the map'")).firstMatch
        XCTAssertTrue(get.waitForExistence(timeout: 5))
        XCTAssertTrue(notice("Closures are old", in: app).exists)
        try edition.set("offline", false)
        scroll(to: get, in: app)
        get.tap()
        XCTAssertTrue(app.staticTexts["The map isn’t on this iPhone yet."].waitForNonExistence(timeout: 60))
        XCTAssertTrue(notice("Closures are old", in: app).waitForNonExistence(timeout: 10))
        closePages(in: app)
        XCTAssertTrue(text("Closures read on", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Closures are old"].exists)
    }

    func testDeletesAMap() throws {
        let app = try launched()
        openMaps(in: app)
        let space = app.staticTexts["map-space"]
        XCTAssertTrue(space.label.hasPrefix("1 of 13 regions, "), space.label)
        showTheRegions(in: app)
        // Those on the iPhone come first.
        let region = region(TestEdition.northeast, in: app)
        let delete = button("Delete, ", in: region)
        XCTAssertTrue(delete.isHittable)
        XCTAssertLessThan(region.frame.minY, self.region(TestEdition.straits, in: app).frame.minY)
        delete.tap()
        XCTAssertTrue(app.staticTexts["Delete this map?"].waitForExistence(timeout: 5))
        app.buttons["Keep it"].tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(space.label.hasPrefix("1 of 13 regions, "), space.label)
        delete.tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForExistence(timeout: 5))
        app.buttons.matching(identifier: "Delete").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(space.label.hasPrefix("No map on this iPhone yet."), space.label)
        XCTAssertFalse(delete.exists)

        // Its trails stay.
        open("Norway Ridge Pathway", in: app)
        XCTAssertTrue(app.staticTexts["The map isn’t on this iPhone yet."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Start hike"].exists)
    }

    /// From the south end of one trail to the end of the other, which lies in the next region.
    func testARouteOverABorderNeedsBothMaps() throws {
        let edition = try edition()
        let points = [
            (45.62511, -84.486955), (45.625627, -84.487038), (45.626131, -84.487084), (45.626671, -84.487136),
            (45.627373, -84.487174), (45.628121, -84.487188), (45.631093, -84.487127), (45.632819, -84.487061),
            (45.633144, -84.487056), (45.633389, -84.487189), (45.633296, -84.487212), (45.633128, -84.487471),
            (45.633107, -84.48801), (45.632686, -84.488276), (45.632187, -84.488449), (45.630757, -84.488951),
            (45.630612, -84.489015),
        ]
        let gpx = """
            <gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><name>Over the border</name>\
            <trkseg>\(points.map { "<trkpt lat=\"\($0.0)\" lon=\"\($0.1)\"/>" }.joined())</trkseg></trk></gpx>
            """
        let file = edition.folder.appending(path: "route.gpx")
        try gpx.write(to: file, atomically: true, encoding: .utf8)
        let app = edition.app()
        app.launchEnvironment["TRAILS_ROUTE"] = file.path
        app.launch()
        XCTAssertTrue(app.staticTexts["Over the border"].waitForTheTrails())
        // Only the map of one of the two regions is there.
        XCTAssertTrue(app.staticTexts["The map isn’t on this iPhone yet."].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "The map isn’t on this iPhone yet.").count, 1)
        XCTAssertTrue(text("One map for the whole region: Straits", in: app).exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Get the map'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["The map isn’t on this iPhone yet."].waitForNonExistence(timeout: 60))
        XCTAssertTrue(app.otherElements["missing-map"].waitForNonExistence(timeout: 60))
    }

    // MARK: Steps

    private func edition(
        daysOld: Double = 0, daysOldInApp: Double? = nil, change: (inout TestEdition) -> Void = { _ in }
    ) throws -> TestEdition {
        var edition = try TestEdition(daysOld: daysOld, daysOldInApp: daysOldInApp)
        change(&edition)
        addTeardownBlock { @MainActor [edition] in edition.remove() }
        return edition
    }

    private func launched(change: (inout TestEdition) -> Void = { _ in }) throws -> XCUIApplication {
        let app = try edition(change: change).app()
        app.launch()
        return app
    }

    private func text(_ start: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func wait(for progress: XCUIElement, toSay words: String) {
        let says = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label BEGINSWITH %@", words), object: progress)
        XCTAssertEqual(
            XCTWaiter.wait(for: [says], timeout: 15), .completed,
            "Not “\(words)”, but “\(progress.exists ? progress.label : "nothing")”")
    }

    private func openMaps(in app: XCUIApplication) {
        openSettings("Maps on this iPhone", in: app)
        XCTAssertTrue(app.staticTexts["map-space"].waitForExistence(timeout: 5))
    }

    /// The page opens with the map in sight, and the list is what the sheet is pulled up for.
    private func showTheRegions(in app: XCUIApplication) { raiseTheSheet(in: app) }

    private func button(_ start: String, in element: XCUIElement) -> XCUIElement {
        element.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// In Northeast Michigan, with no trailhead near, and far enough from the next region.
    private static var awayFromTrails: Place { (44.95, -83.62) }

    private func region(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["region-\(id)"].firstMatch
    }
}

extension XCUIElement {
    fileprivate var saysHowMany: Bool { label.hasSuffix("on this map") }
}
