import CryptoKit
import XCTest

/// The full map: moved with a finger, closer and farther with the crown, and a tap on a trail. The trails and the map are those
/// in the app; `TEST_RUNNER_MAPS_FROM=<folder>` adds the regions from close up.
@MainActor
final class WatchMapUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private func launchWithMaps(
        _ arguments: [String] = [], from folder: URL? = nil, largeText: Bool = false
    ) -> XCUIApplication {
        launch(arguments, largeText: largeText) {
            $0.launchEnvironment["MAPS_FROM"] = folder?.path ?? ProcessInfo.processInfo.environment["MAPS_FROM"]
        }
    }

    /// The map before a hike, around a place where the hiker stands.
    /// - Parameter folder: Where the maps of the regions are. Nil for those that whoever runs the tests has given.
    private func openMap(at place: Place, from folder: URL? = nil, largeText: Bool = false) -> XCUIApplication {
        self.place(place)
        endAnyHike(launch())
        let app = launchWithMaps(from: folder, largeText: largeText)
        tapTheMap(in: app, at: place, largeText: largeText)
        XCTAssertTrue(map(app).waitForExistence(timeout: 10), app.debugDescription)
        return app
    }

    /// From the opening of the app until its sign of the map was tapped.
    private func tapTheMap(in app: XCUIApplication, at place: Place, largeText: Bool = false) {
        XCTAssertTrue(app.buttons.firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        let nearest = app.buttons["Show the nearest first"]
        if nearest.exists { nearest.tap() }
        allow(in: app, standingAt: place) {
            app.buttons.firstMatch.exists && !app.buttons["Finding you"].exists && !nearest.exists
        }
        sleep(1)
        picture("start-with-map" + (largeText ? "-large" : ""))
        // With large text a trailhead takes all of the screen.
        reach(app.buttons.matching(identifier: "open-map"), in: app).tap()
    }

    /// Until VoiceOver says so of the map.
    private func wait(_ app: XCUIApplication, for words: String, seconds: Double = 15) {
        let says = NSPredicate { _, _ in self.sight(app).contains(words) }
        let result = XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(predicate: says, object: nil)], timeout: seconds)
        XCTAssertEqual(result, .completed, "“\(sight(app))” and not “\(words)”")
    }

    private func drag(_ app: XCUIApplication, by way: CGVector) {
        let window = app.windows.firstMatch
        // On a small watch the card is over the middle, and what begins on it is for the card.
        let isCovered = card(app).exists && card(app).frame.minY < window.frame.midY + 10
        let y = isCovered ? card(app).frame.minY / 2 / window.frame.height : 0.5
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(way), withVelocity: .default, thenHoldForDuration: 0)
        sleep(2)
    }

    private func trails(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'trail-'"))
    }

    private func card(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["map-card"].firstMatch
    }

    /// The way back to the hiker, which is always on the map and can always be tapped.
    private func toMe(_ app: XCUIApplication) -> XCUIElement { app.buttons["Show where you are"].firstMatch }

    private func checkTheWayBack(_ app: XCUIApplication, isThere: Bool, line: UInt = #line) {
        XCTAssertTrue(toMe(app).isHittable, app.debugDescription, line: line)
        XCTAssertEqual(toMe(app).value as? String == "In the middle", isThere, sight(app), line: line)
    }

    // MARK: Before a hike

    func testFindATrailOnTheMap() { findATrail() }
    func testFindATrailOnTheMapWithLargeText() { findATrail(largeText: true) }

    private func findATrail(largeText: Bool = false) {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        let app = openMap(at: Self.onTrail, largeText: largeText)
        wait(app, for: "Around you")
        sleep(3)
        picture("map-around-you")
        checkTheWayBack(app, isThere: true)

        // Moved, and back.
        let before = sight(app)
        drag(app, by: CGVector(dx: -70, dy: -40))
        XCTAssertFalse(sight(app).contains("Around you"), sight(app))
        checkTheWayBack(app, isThere: false)
        picture("map-moved")
        toMe(app).tap()
        wait(app, for: "Around you")
        XCTAssertEqual(sight(app), before)
        checkTheWayBack(app, isThere: true)

        // Farther and closer.
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
        sleep(2)
        XCTAssertTrue(sight(app).contains("Around you") && sight(app) != before, sight(app))
        picture("map-closer")
        seeAll(app)
        sleep(2)
        checkTheWayBack(app, isThere: false)
        picture("map-all")
        toMe(app).tap()
        sleep(3)

        // The trail under the hiker, and its page.
        let trail = trails(app).firstMatch
        XCTAssertTrue(trail.waitForExistence(timeout: 15), app.debugDescription)
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(card(app).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(card(app).label.contains("mi"), card(app).label)
        sleep(2)
        picture("map-card")
        // The card is over the middle of a small watch, so the map has made room for what was tapped.
        let window = app.windows.firstMatch.frame
        XCTAssertEqual(sight(app).contains("Around you"), card(app).frame.minY > window.midY + 16, sight(app))
        // The way back is above the card, also after a look elsewhere.
        XCTAssertLessThan(toMe(app).frame.midY, card(app).frame.minY)
        drag(app, by: CGVector(dx: -60, dy: 0))
        checkTheWayBack(app, isThere: false)
        toMe(app).tap()
        wait(app, for: "Around you")
        sleep(2)
        checkTheWayBack(app, isThere: true)
        XCTAssertTrue(card(app).exists)
        picture("map-card-around-you")
        card(app).tap()
        XCTAssertTrue(app.buttons["Start hike"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        picture("map-to-the-trail")
    }

    /// Without a place there is all of Michigan, and a tap comes closer.
    func testTheMapWithoutALocation() { openWithoutALocation() }
    func testTheMapWithoutALocationWithLargeText() { openWithoutALocation(largeText: true) }

    private func openWithoutALocation(largeText: Bool = false) {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        endAnyHike(launch())
        let app = launchWithMaps(["-withoutLocation", "YES"], largeText: largeText)
        XCTAssertTrue(app.buttons["open-map"].waitForExistence(timeout: 20), app.debugDescription)
        sleep(1)
        picture("start-without-a-location")
        reach(app.buttons.matching(identifier: "open-map"), in: app).tap()
        XCTAssertTrue(map(app).waitForExistence(timeout: 10), app.debugDescription)
        wait(app, for: "All of Michigan")
        sleep(3)
        picture("map-without-a-location")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)).tap()
        sleep(3)
        XCTAssertNotEqual(sight(app), "All of Michigan")
        picture("map-came-closer")
        app.buttons["Close the map"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "open-map").firstMatch.waitForExistence(timeout: 5))
    }

    /// The hiker asks where they are only once the card of a trail lies over the middle of the map.
    func testWhereYouAreWithACardOpen() { whereWithACard() }
    func testWhereYouAreWithACardOpenAndLargeText() { whereWithACard(largeText: true) }

    private func whereWithACard(largeText: Bool = false) {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        place(Self.onTrail)
        endAnyHike(launch())
        for mayKnow in [true, false] {
            let app = launchWithMaps([mayKnow ? "-withoutLocation" : "-locationDenied", "YES"], largeText: largeText)
            XCTAssertTrue(app.buttons["open-map"].waitForExistence(timeout: 20), app.debugDescription)
            reach(app.buttons.matching(identifier: "open-map"), in: app).tap()
            XCTAssertTrue(map(app).waitForExistence(timeout: 10), app.debugDescription)
            wait(app, for: "All of Michigan")
            // Around Traverse City, where there are many trails. The middle of the state is in Lake Michigan.
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
            sleep(2)
            // That is as far as the trails can be told apart. A bit closer they are listed too.
            XCUIDevice.shared.rotateDigitalCrown(delta: 0.1)
            XCTAssertTrue(trails(app).firstMatch.waitForExistence(timeout: 15), app.debugDescription)
            sleep(2)
            // Not one at the edge, where the buttons are.
            let free = app.windows.firstMatch.frame.insetBy(dx: 30, dy: 55)
            let trail = trails(app).allElementsBoundByIndex.first { free.contains($0.frame) }
            XCTAssertNotNil(trail, app.debugDescription)
            trail?.tap()
            XCTAssertTrue(card(app).waitForExistence(timeout: 5), app.debugDescription)
            sleep(1)
            app.buttons["Find you on the map"].firstMatch.tap()
            if mayKnow {
                XCTAssertTrue(toMe(app).waitForExistence(timeout: 15), app.debugDescription)
                wait(app, for: "Around you")
                sleep(3)
                // Above the card, which lies over the middle of a small watch, and not under it.
                let window = app.windows.firstMatch.frame
                if window.height < 230 { XCTAssertLessThan(card(app).frame.minY - 16, window.midY) }
                checkTheWayBack(app, isThere: true)
                XCTAssertTrue(card(app).exists)
                picture("map-first-place-with-card")
            } else {
                let why = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Allow it in Settings'"))
                XCTAssertTrue(why.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
                XCTAssertFalse(card(app).exists)
                picture("map-location-denied")
            }
        }
    }

    // MARK: During one

    func testLookElsewhereDuringAHike() { lookElsewhere() }
    func testLookElsewhereDuringAHikeWithLargeText() { lookElsewhere(largeText: true) }

    private func lookElsewhere(largeText: Bool = false) {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        place(Self.towardsDeadEnd[0])
        endAnyHike(launch())
        let app = launchWithMaps(["-withoutReroutes", "YES"], largeText: largeText)
        let start = app.buttons["Start hike"].firstMatch
        XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 20))
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: Self.towardsDeadEnd[0]) { start.exists }
        reach(app.buttons.matching(identifier: "Start hike"), in: app).tap()
        // What is closed there is said first.
        if app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Partly closed: '")).firstMatch
            .waitForExistence(timeout: 5)
        {
            tap("Start hike", in: app)
        }
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.towardsDeadEnd[0]) { face(app).exists }
        stand(at: Self.towardsDeadEnd[0], untilFaceSays: "On the trail", in: app)

        face(app).tap()
        XCTAssertTrue(map(app).waitForExistence(timeout: 5))
        wait(app, for: "Around you")
        sleep(3)
        picture("hike-full-map")
        seeAll(app)
        picture("hike-full-map-all")
        toMe(app).tap()
        sleep(2)
        checkTheWayBack(app, isThere: true)
        drag(app, by: CGVector(dx: 60, dy: 60))
        XCTAssertFalse(sight(app).contains("Around you"), sight(app))
        picture("hike-full-map-elsewhere")
        // Whatever trail this is, nobody can start it now.
        trails(app).firstMatch.tap()
        XCTAssertTrue(card(app).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons.matching(identifier: "map-card").firstMatch.exists)
        picture("hike-full-map-card")
        toMe(app).tap()
        wait(app, for: "Around you")
        checkTheWayBack(app, isThere: true)

        // A warning comes to the front, wherever the map is.
        walk(Self.towardsDeadEnd)
        XCTAssertTrue(face(app).waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(face(app).label.hasPrefix("Closed ahead"), face(app).label)
        picture("hike-warning-over-the-map")
        endAnyHike(app)
    }

    // MARK: From close up

    /// A few squares of the real map of a region, around the middle of Marquette. (c) OpenStreetMap contributors. Made with the `cut.py`
    /// of TrailKit's tests.
    private static let townMap = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "Fixtures/town.pmtiles")
    private static let town = (46.543750, -87.385254)

    /// With the map of the region there are more roads and paths, and without it the same view still opens.
    func testFromCloseUpWithAndWithoutTheMapOfTheRegion() throws { try closeUp() }
    func testFromCloseUpWithAndWithoutTheMapOfTheRegionAndLargeText() throws { try closeUp(largeText: true) }

    private func closeUp(largeText: Bool = false) throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        var details: [String: Int] = [:]
        for name in ["without", "with"] {
            let folder = root.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if name == "with" {
                try FileManager.default.copyItem(at: Self.townMap, to: folder.appending(path: "region.pmtiles"))
            }
            let app = openMap(at: Self.town, from: folder, largeText: largeText)
            wait(app, for: "Around you")
            sleep(4)
            picture("map-close-up-\(name)" + (largeText ? "-large" : ""))
            details[name] = try self.details()
        }
        let (without, with) = (try XCTUnwrap(details["without"]), try XCTUnwrap(details["with"]))
        print("DETAILS", without, with)
        XCTAssertGreaterThan(with, without + without / 8)
    }

    /// A map has come from the iPhone, and the signed trails name it. It closes the app where it is drawn, for real. Opened again, the app
    /// goes on without it, and the map opens at the same place.
    func testAMapThatClosesTheAppIsLeftAside() throws {
        let region = "central-upper-peninsula"
        let edition = try TestEdition(watchMaps: [region: Self.townMap])
        addTeardownBlock { @MainActor in edition.remove() }
        let hash = SHA256.hash(data: try Data(contentsOf: Self.townMap)).map { String(format: "%02x", $0) }.joined()
        place(Self.town)
        endAnyHike(launch())
        func open(_ prepare: (XCUIApplication) -> Void = { _ in }) -> XCUIApplication {
            launch(with: edition) {
                $0.launchEnvironment["TRAILGOOD_STOP_AT"] = "drawMap"
                prepare($0)
            }
        }
        var shelf = URL.temporaryDirectory
        var app = open {
            // Where the app puts what the iPhone sends until it has looked at it.
            shelf = URL(filePath: ($0.launchEnvironment["TRAILS_ROOT"] ?? "") + "-maps", directoryHint: .isDirectory)
            let new = shelf.appending(path: "new", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: Self.townMap, to: new.appending(path: "\(hash).test"))
        }
        let map = shelf.appending(path: "\(region).\(hash).pmtiles").path
        for _ in 0..<40 where !FileManager.default.fileExists(atPath: map) { usleep(500_000) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: map), "It was never taken in")
        tapTheMap(in: app, at: Self.town)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 20), "It didn’t close")

        app = open()
        tapTheMap(in: app, at: Self.town)
        wait(app, for: "Around you")
        sleep(4)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(FileManager.default.fileExists(atPath: map))
        picture("map-close-up-aside")
    }

    /// How many points in the middle of the screen look other than the one next to them.
    private func details() throws -> Int {
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let (width, height) = (image.width, image.height)
        var points = [UInt8](repeating: 0, count: width * height)
        try points.withUnsafeMutableBytes {
            let context = try XCTUnwrap(
                CGContext(
                    data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // Not the clock, which goes on, nor the buttons.
        return (height / 4..<height * 3 / 4).reduce(0) { sum, row in
            sum + (0..<width - 1).count { abs(Int(points[row * width + $0]) - Int(points[row * width + $0 + 1])) > 8 }
        }
    }

    // MARK: Pictures

    /// Three views for whoever wants to see the map itself. Only with the regions.
    func testPictures() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MAPS_FROM"] == nil, "Without the regions")
        for (name, place) in [
            ("park", (46.5750, -85.2560)), ("town", (42.2808, -83.7430)), ("detroit", (42.3400, -83.0500)),
        ] as [(String, Place)] {
            let app = openMap(at: place)
            wait(app, for: "Around you")
            sleep(5)
            picture("look-\(name)")
            XCUIDevice.shared.rotateDigitalCrown(delta: 0.3)
            sleep(4)
            picture("look-\(name)-closer")
            guard name == "park" else { continue }
            seeAll(app)
            sleep(4)
            picture("look-all")
        }
    }
}
