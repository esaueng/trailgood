import XCTest

/// The three hike screens, the pages next to them, and what they look like. The pictures are for DESIGN.md's check.
@MainActor
final class WatchLooksUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private func start(_ arguments: [String] = [], at place: Place, largeText: Bool = false) -> XCUIApplication {
        self.place(place)
        endAnyHike(launch())
        let app = launch(arguments, largeText: largeText)
        let start = app.buttons["Start hike"].firstMatch
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: place) { start.exists }
        reach(app.buttons.matching(identifier: "Start hike"), in: app).tap()
        let partly = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Partly closed:'")).firstMatch
        if partly.waitForExistence(timeout: 4) { tap("Start hike", in: app) }
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: place) { face(app).exists }
        return app
    }

    private func turnTheCrown(_ delta: Double) {
        XCUIDevice.shared.rotateDigitalCrown(delta: delta)
        sleep(2)
    }

    private func isOnScreen(_ name: String, _ app: XCUIApplication) -> Bool {
        let found = app.descendants(matching: .any)[name].firstMatch
        return found.exists && abs(found.frame.midY - app.windows.firstMatch.frame.midY) < 40
    }

    private func openTheChoice(_ app: XCUIApplication) {
        face(app).press(forDuration: 1)
        let any = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'look-'")).firstMatch
        XCTAssertTrue(any.waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
    }

    private func swipe(left: Bool, _ app: XCUIApplication) {
        let window = app.windows.firstMatch
        let (right, middle) = (CGVector(dx: 0.85, dy: 0.5), CGVector(dx: 0.1, dy: 0.5))
        window.coordinate(withNormalizedOffset: left ? right : middle).press(
            forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: left ? middle : right),
            withVelocity: .slow, thenHoldForDuration: 0.05)
        sleep(1)
    }

    /// Picks a hike screen as a hiker does. During a hike watchOS starts the app by itself, so a test can't tell it another way.
    private func pick(_ name: String, in app: XCUIApplication) {
        openTheChoice(app)
        let look = app.buttons["look-\(name)"]
        // From one end to the other, and back.
        for left in [false, false, true, true] {
            if look.exists, abs(look.frame.midX - app.windows.firstMatch.frame.midX) < 20 { break }
            swipe(left: left, app)
        }
        look.tap()
        XCTAssertTrue(face(app).waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
    }

    /// Touch and hold, one swipe, one tap. It is still there after the app was killed.
    func testTheChoiceIsKept() {
        var app = start(at: Self.onTrail)
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        openTheChoice(app)
        XCTAssertTrue(app.buttons["look-ring"].isSelected)
        picture("choice-ring")
        swipe(left: true, app)
        picture("choice-map")
        swipe(left: true, app)
        picture("choice-number")
        app.buttons["look-number"].tap()
        XCTAssertTrue(face(app).waitForExistence(timeout: 5))
        picture("choice-made")

        app = launch()
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        openTheChoice(app)
        XCTAssertTrue(app.buttons["look-number"].isSelected)
        // A tap on the one that is picked already closes it too.
        app.buttons["look-number"].tap()
        // Back to what everybody has at first, for the tests after this one.
        pick("ring", in: app)
        endAnyHike(app)
    }

    /// The crown turns hike, climb and numbers, and a new warning is never missed on one of the others.
    func testTheCrownTurnsThePages() {
        let app = start(at: Self.onTrail)
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        walk(Array(Self.trail.prefix(6)))
        XCTAssertTrue(isOnScreen("face", app))
        turnTheCrown(0.5)
        XCTAssertTrue(isOnScreen("climb", app), app.debugDescription)
        picture("climb")
        turnTheCrown(0.5)
        XCTAssertTrue(isOnScreen("numbers", app), app.debugDescription)
        for words in ["hiked", "time"] {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", words)).firstMatch.exists)
        }
        let sunset = NSPredicate(format: "label BEGINSWITH 'Sunset at'")
        XCTAssertTrue(app.descendants(matching: .any).matching(sunset).firstMatch.exists)
        picture("numbers")

        // The warning comes to the front by itself, and makes room for the map.
        stand(at: Self.offTrail, untilFaceSays: "Off the trail", in: app)
        XCTAssertTrue(isOnScreen("face", app))
        picture("off-the-trail-whole")
        sleep(7)
        picture("off-the-trail-edge")
        XCTAssertTrue(face(app).label.hasPrefix("Off the trail"), face(app).label)
        // The other pages say it too.
        turnTheCrown(0.5)
        XCTAssertTrue(isOnScreen("climb", app), app.debugDescription)
        picture("climb-off-the-trail")
        turnTheCrown(-0.5)
        XCTAssertTrue(isOnScreen("face", app))
        stand(at: Self.trail[5], untilFaceSays: "On the trail", in: app)
        endAnyHike(app)
    }

    /// The same moments on all three.
    func testEveryScreen() { tour(largeText: false) }
    func testEveryScreenWithLargeText() { tour(largeText: true) }

    private func tour(largeText: Bool) {
        let app = start(at: Self.onTrail, largeText: largeText)
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        walk(Array(Self.trail.prefix(9)))
        let end = largeText ? "-large" : ""
        for name in ["map", "number", "ring"] {
            pick(name, in: app)
            stand(at: Self.trail[8], untilFaceSays: "On the trail", in: app)
            picture("look-\(name)\(end)")
            stand(at: Self.offTrail, untilFaceSays: "Off the trail", in: app)
            picture("look-\(name)-off-whole\(end)")
            // Then the map comes back.
            sleep(7)
            picture("look-\(name)-off-edge\(end)")
            stand(at: Self.trail[8], untilFaceSays: "On the trail", in: app)
            openButtons(app)
            tap("Way back", in: app)
            stand(at: Self.trail[8], untilFaceSays: "to the start", in: app)
            picture("look-\(name)-way-back\(end)")
            openButtons(app)
            tap("Keep hiking", in: app)
            stand(at: Self.trail[8], untilFaceSays: "On the trail", in: app)
        }
        endAnyHike(app)
    }

    /// Far off a turn is next to the clock, and close to it it has the number, on all three.
    func testATurnOnEveryScreen() { turnTour(largeText: false) }
    func testATurnOnEveryScreenWithLargeText() { turnTour(largeText: true) }

    private func turnTour(largeText: Bool) {
        let way = Self.turningOff
        let app = start(at: way[0], largeText: largeText)
        stand(at: way[0], untilFaceSays: "On the trail", in: app)
        var from = 0
        for (moment, to, words) in [
            ("far", 6, "Left in "), ("near", 12, "turn left"), ("here", Self.turnHere, "Turn left"),
        ] {
            walk(Array(way[from...to]))
            from = to
            for name in ["map", "number", "ring"] {
                pick(name, in: app)
                stand(at: way[to], untilFaceSays: words, in: app)
                picture("turn-\(moment)-\(name)\(largeText ? "-large" : "")")
            }
        }
        walk(Array(way[from...]))
        XCTAssertFalse(face(app).label.localizedCaseInsensitiveContains("turn left"), face(app).label)
        stand(at: way[way.count - 1], untilFaceSays: "On the trail", in: app)
        endAnyHike(app)
    }

    /// Who stands at a turn has the map as it was, also without a compass, so that the arrow and the line go the same way.
    func testStandingAtATurn() { standAtATurn(says: "turn left", name: "stands") }
    func testStandingAtATurnWithLargeText() { standAtATurn(says: "turn left", name: "stands", largeText: true) }

    /// Facing back, nobody could use a hand.
    func testFacingElsewhereAtATurn() { standAtATurn(["-compass", "25"], says: "look at the map", name: "faces-back") }
    func testFacingElsewhereAtATurnWithLargeText() {
        standAtATurn(["-compass", "25"], says: "look at the map", name: "faces-back", largeText: true)
    }

    private func standAtATurn(_ arguments: [String] = [], says words: String, name: String, largeText: Bool = false) {
        let way = Self.turningOff
        let app = start(arguments, at: way[0], largeText: largeText)
        stand(at: way[0], untilFaceSays: "On the trail", in: app)
        pick("map", in: app)
        walk(Array(way[0...13]))
        XCTAssertTrue(face(app).label.contains("turn left"), face(app).label)
        // So long that the way they went doesn't say any more which way they face.
        for _ in 0..<20 {
            place(way[13])
            sleep(1)
        }
        for look in ["map", "number", "ring"] {
            pick(look, in: app)
            stand(at: way[13], untilFaceSays: words, in: app)
            picture("turn-\(name)-\(look)\(largeText ? "-large" : "")")
        }
        walk(Array(way[13...14]))
        stand(at: way[14], untilFaceSays: "urn left", in: app)
        endAnyHike(app)
    }

    /// The same picture as with the wrist up, only dark. A warning is there at once.
    func testEveryScreenWithTheWristDown() {
        for name in ["ring", "map", "number"] {
            let app = start(look(name) + ["-dimmed", "YES"], at: Self.onTrail)
            stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
            walk(Array(Self.trail.prefix(5)))
            picture("look-dimmed-\(name)")
            stand(at: Self.offTrail, untilFaceSays: "Off the trail", in: app)
            picture("look-dimmed-\(name)-off")
            // Without the look of a dimmed screen, which has no buttons.
            app.terminate()
        }
        endAnyHike(launch())
    }

    /// A closed part is on the screen in all three, once its warning was read as well.
    func testAClosedPartOnEveryScreen() {
        // For the whole hike, as watchOS starts the app again without them when it is killed.
        let app = start(["-withoutReroutes", "YES"], at: Self.towardsDeadEnd[0])
        stand(at: Self.towardsDeadEnd[0], untilFaceSays: "On the trail", in: app)
        for name in ["map", "number", "ring"] {
            pick(name, in: app)
            stand(at: Self.towardsDeadEnd[0], untilFaceSays: "On the trail", in: app)
            XCTAssertTrue(face(app).label.localizedCaseInsensitiveContains("closed"), face(app).label)
            picture("closed-\(name)")
        }
        for name in ["ring", "map", "number"] {
            if name != "ring" { pick(name, in: app) }
            // Not from the start again, where a hike can end.
            walk(Array(Self.towardsDeadEnd[(name == "ring" ? 0 : 1)...]))
            stand(at: Self.towardsDeadEnd[3], untilFaceSays: "Closed ahead", in: app)
            // Whichever is picked, it has the whole screen until something is done about it.
            sleep(7)
            XCTAssertTrue(shows("Way back", in: app), app.debugDescription)
            picture("closed-\(name)-whole")
            tap("Way back", in: app)
            sleep(2)
            XCTAssertFalse(shows("Way back", in: app))
            XCTAssertTrue(face(app).waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(face(app).label.hasPrefix("Closed ahead"), face(app).label)
            picture("closed-\(name)-edge")
            openButtons(app)
            tap("Keep hiking", in: app)
            walk(Self.towardsDeadEnd[1...].reversed())
            stand(at: Self.towardsDeadEnd[1], untilFaceSays: "On the trail", in: app)
        }
        pick("ring", in: app)
        endAnyHike(app)
    }

    func testAClosedPartOnTheOtherPages() { closedOnTheOtherPages() }
    func testAClosedPartOnTheOtherPagesWithLargeText() { closedOnTheOtherPages(largeText: true) }

    /// Nothing was done about it yet. It is in sight on every page, and so are the buttons that a hiker can need just then.
    private func closedOnTheOtherPages(largeText: Bool = false) {
        let app = start(["-withoutReroutes", "YES"], at: Self.towardsDeadEnd[0], largeText: largeText)
        let end = largeText ? "-large" : ""
        stand(at: Self.towardsDeadEnd[0], untilFaceSays: "On the trail", in: app)
        walk(Self.towardsDeadEnd)
        stand(at: Self.towardsDeadEnd[3], untilFaceSays: "Closed ahead", in: app)
        openButtons(app)
        XCTAssertTrue(warning(in: app)?.label.hasPrefix("Closed ahead") == true, app.debugDescription)
        picture("buttons-closed\(end)")
        buttonsAreInSight(app)
        // However far down.
        turnPage(app, down: true)
        XCTAssertTrue(warning(in: app)?.label.hasPrefix("Closed ahead") == true, app.debugDescription)
        picture("buttons-closed-lower\(end)")
        XCTAssertEqual(rowsOfAButtonBehindTheWarning(), 0, "A button shines through behind the words of the warning")
        swipe(left: true, app)
        XCTAssertTrue(shows("Way back", in: app), app.debugDescription)
        // A busy Mac takes long for all that, and without a new fix it would be the signal that is lost.
        stand(at: Self.towardsDeadEnd[3], untilFaceSays: "Closed ahead", in: app)
        turnTheCrown(1)
        XCTAssertTrue(isOnScreen("numbers", app), app.debugDescription)
        XCTAssertTrue(warning(in: app)?.label.hasPrefix("Closed ahead") == true, app.debugDescription)
        picture("numbers-closed\(end)")
        turnTheCrown(-1)
        stand(at: Self.towardsDeadEnd[3], untilFaceSays: "Closed ahead", in: app)
        // It still waits to be dealt with.
        XCTAssertTrue(shows("Way back", in: app), app.debugDescription)
        endAnyHike(app)
    }

    func testOffTheTrailTheOtherPagesShowWhatIsClosed() { offTheTrailNearAClosedPart() }
    func testOffTheTrailTheOtherPagesShowWhatIsClosedWithLargeText() { offTheTrailNearAClosedPart(largeText: true) }

    /// The title is about something else then, and there is no room for the note.
    private func offTheTrailNearAClosedPart(largeText: Bool = false) {
        let end = largeText ? "-large" : ""
        let app = start(["-withoutReroutes", "YES"], at: Self.towardsDeadEnd[0], largeText: largeText)
        stand(at: Self.towardsDeadEnd[0], untilFaceSays: "On the trail", in: app)
        // While all is well the page has its name, and what is closed is said all the same.
        openButtons(app)
        XCTAssertGreaterThan(redRowsAtTheTop() ?? 0, 10, "Nothing red on the page")
        picture("buttons-partly-closed\(end)")
        buttonsAreInSight(app)
        swipe(left: true, app)

        let beside: Place = (45.1089, -84.3834)
        walk(Self.towardsDeadEnd)
        stand(at: beside, untilFaceSays: "Off the trail", in: app)
        sleep(7)
        openButtons(app)
        picture("buttons-off-near-closed\(end)")
        XCTAssertTrue(warning(in: app)?.label.hasPrefix("Off the trail") == true, app.debugDescription)
        XCTAssertGreaterThan(redRowsAtTheTop() ?? 0, 10, "Nothing red on the page")
        buttonsAreInSight(app)
        turnPage(app, down: true)
        XCTAssertEqual(rowsOfAButtonBehindTheWarning(), 0, "A button shines through behind the words of the warning")
        swipe(left: true, app)
        // Without a new fix it would be the signal that is lost.
        for second in 0..<6 {
            place((beside.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), beside.longitude))
            sleep(1)
        }
        stand(at: beside, untilFaceSays: "Off the trail", in: app)
        turnTheCrown(1)
        XCTAssertTrue(isOnScreen("numbers", app), app.debugDescription)
        picture("numbers-off-near-closed\(end)")
        XCTAssertTrue(warning(in: app)?.label.hasPrefix("Off the trail") == true, app.debugDescription)
        XCTAssertGreaterThan(redRowsAtTheTop() ?? 0, 10, "Nothing red on the page")
        turnTheCrown(-1)
        endAnyHike(app)
    }

    /// All of them, before anything is scrolled, and of one size.
    private func buttonsAreInSight(_ app: XCUIApplication) {
        let screen = app.windows.firstMatch.frame
        let (pause, end) = (app.buttons["Pause"].frame, app.buttons["End"].frame)
        for (name, frame) in [("Pause", pause), ("End", end)] {
            XCTAssertTrue(screen.contains(frame), "\(name) is cut off: \(frame) on \(screen)")
            XCTAssertGreaterThanOrEqual(frame.height, 49.5, name)
        }
        XCTAssertEqual(pause.height, end.height, accuracy: 1)
        XCTAssertEqual(pause.width, end.width, accuracy: 1)
    }

    /// The words of what is wrong that are on the screen, on another page than the hike screen.
    private func warning(in app: XCUIApplication) -> XCUIElement? {
        let screen = app.windows.firstMatch.frame
        return app.descendants(matching: .any).matching(identifier: "warning").allElementsBoundByIndex.first {
            $0.exists && screen.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
        }
    }

    /// The colors of each row of the screen.
    private func rows() -> [[(red: Int, green: Int, blue: Int)]]? {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return nil }
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let context else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (0..<height).map { row in
            (0..<width).map {
                let at = 4 * (row * width + $0)
                return (Int(pixels[at]), Int(pixels[at + 1]), Int(pixels[at + 2]))
            }
        }
    }

    /// Only what is closed is of this red: the sign of the watch for a missing iPhone is darker.
    private func isRed(_ color: (red: Int, green: Int, blue: Int)) -> Bool {
        color.red > 230 && (120...185).contains(color.green) && (110...175).contains(color.blue)
    }

    /// Above the middle of the screen.
    private func redRowsAtTheTop() -> Int? {
        rows().map { rows in rows.prefix(rows.count / 2).count { $0.contains(where: isRed) } }
    }

    /// How many rows of the screen, down to the last one of the warning, have the color of a button in them.
    /// Nil when no warning can be seen.
    private func rowsOfAButtonBehindTheWarning() -> Int? {
        guard let rows = rows(), let last = rows.lastIndex(where: { $0.contains(where: isRed) }) else { return nil }
        return rows[...last].count {
            $0.contains { $0.green > 40 && $0.green > $0.red + 12 && $0.blue > $0.red + 12 }
        }
    }

    /// Big number has no map on it, so the button opens the large one.
    func testSeeTheMapShowsAMap() {
        let app = start(["-withoutReroutes", "YES"], at: Self.towardsDeadEnd[0])
        stand(at: Self.towardsDeadEnd[0], untilFaceSays: "On the trail", in: app)
        pick("number", in: app)
        for name in ["number", "ring"] {
            if name == "ring" { pick(name, in: app) }
            if name == "number" { walk(Array(Self.towardsDeadEnd[...1])) }
            // Who is on the way back already has only the map to ask for.
            openButtons(app)
            tap("Way back", in: app)
            walk(Array(Self.towardsDeadEnd[1...]))
            stand(at: Self.towardsDeadEnd[3], untilFaceSays: "Closed ahead", in: app)
            XCTAssertTrue(shows("See the map", in: app), app.debugDescription)
            picture("closed-see-the-map-\(name)")
            tap("See the map", in: app)
            sleep(1)
            let close = app.buttons["Close the map"].firstMatch
            XCTAssertEqual(close.exists, name == "number", app.debugDescription)
            picture("closed-the-map-\(name)")
            if close.exists { close.tap() }
            XCTAssertTrue(face(app).waitForExistence(timeout: 5))
            // It was read.
            XCTAssertFalse(shows("See the map", in: app))
            XCTAssertTrue(face(app).label.hasPrefix("Closed ahead"), face(app).label)
            openButtons(app)
            tap("Keep hiking", in: app)
            walk(Self.towardsDeadEnd[1...].reversed())
            stand(at: Self.towardsDeadEnd[1], untilFaceSays: "On the trail", in: app)
        }
        endAnyHike(app)
    }

    /// Nobody knows where the hiker is: the last place is shown as an old one.
    func testNoGPS() {
        let app = start(at: Self.onTrail)
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        walk(Array(Self.trail.prefix(6)))
        for _ in 0..<90 where !face(app).label.contains("GPS signal lost") {
            place(Self.trail[5], accuracy: 900)
            sleep(1)
        }
        XCTAssertTrue(face(app).label.contains("GPS signal lost"), face(app).label)
        picture("no-gps")
        stand(at: Self.trail[5], untilFaceSays: "On the trail", in: app)
        endAnyHike(app)
    }
}
