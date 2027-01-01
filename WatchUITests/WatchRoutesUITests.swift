import XCTest

/// The hiker's own routes and favorites, as the iPhone app has them in its files. The app takes them in the way it takes those
/// that come from an iPhone.
@MainActor
struct TestOwnList {
    private struct Route {
        var id = UUID().uuidString
        let name: String
        let line: [XCTestCase.Place]
        var isWalked = false
    }

    private let folder = URL.temporaryDirectory.appending(path: "Own-\(UUID())", directoryHint: .isDirectory)

    /// - Parameters:
    ///   - trails: Those with a star.
    ///   - routes: By name. Those with a star come first in the list, before the trails.
    init(
        trails: [String], starred: [(name: String, line: [XCTestCase.Place])],
        walked: [(name: String, line: [XCTestCase.Place])]
    ) throws {
        let routes = starred.map { Route(name: $0.name, line: $0.line) }
        let others = walked.map { Route(name: $0.name, line: $0.line, isWalked: true) }
        let store = folder.appending(path: "Routes", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        for (i, route) in (routes + others).enumerated() {
            var file: [String: Any] = [
                "version": 1, "id": route.id, "name": route.name, "savedAt": 1000 - i,
                "line": route.line.map { ["latitude": $0.latitude, "longitude": $0.longitude] },
            ]
            if route.isWalked { file["walkedOn"] = UUID().uuidString }
            try JSONSerialization.data(withJSONObject: file).write(to: store.appending(path: "\(route.id).json"))
        }
        let stars: [String: Any] = [
            "version": 1, "trails": trails.enumerated().map { ["id": $1, "at": 100 - $0] },
            "routes": routes.enumerated().map { ["id": $1.id, "at": 1000 - $0] },
        ]
        try JSONSerialization.data(withJSONObject: stars).write(to: folder.appending(path: "trails.json"))
    }

    func use(in app: XCUIApplication) { app.launchEnvironment["OWN_FROM"] = folder.path }
    /// It comes from the iPhone while the app is open with this one.
    func follow(with next: TestOwnList) throws {
        try FileManager.default.moveItem(at: next.folder, to: folder.appending(path: "Next"))
    }
    /// The app has the list from before still, to go back to.
    var hasBefore: Bool { FileManager.default.fileExists(atPath: folder.appending(path: "OnWatch/before").path) }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@MainActor
final class WatchRoutesUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    /// Along the closed part of the High Country Pathway, at the bridge over the Black River.
    private static var overTheBridge: [Place] {
        towardsClosed.suffix(8) + [
            (45.117328, -84.377537), (45.117047, -84.377285), (45.116707, -84.37708), (45.116104, -84.377153),
            (45.115507, -84.376982), (45.114894, -84.376967), (45.114374, -84.37705), (45.114162, -84.37804),
        ]
    }
    /// From the end of one trail onto another one, "Trail 3: Power line", 260 m on.
    private static var ontoAnother: [Place] {
        [
            (45.326115, -83.499982), (45.326012, -83.499962), (45.325661, -83.50007), (45.325375, -83.500361),
            (45.325114, -83.500591), (45.324941, -83.500771), (45.324752, -83.500846), (45.32438, -83.500984),
            (45.324174, -83.501036), (45.323992, -83.501186), (45.323844, -83.500939), (45.32236, -83.498487),
        ]
    }
    /// In a field, on no trail.
    private static var field: [Place] { (0..<30).map { (43.5, -84.9 + Double($0) * 0.0004) } }

    private func open(at place: Place, largeText: Bool = false) throws -> XCUIApplication {
        endAnyHike(launch())
        let edition = try TestEdition()
        let own = try TestOwnList(
            trails: ["norway-ridge-pathway", "chippewa-hills-pathway"],
            starred: [("Morning walk", Self.trail), ("Over the bridge", Self.overTheBridge)],
            walked: [("Behind the barn", Self.field)])
        addTeardownBlock { @MainActor in
            edition.remove()
            own.remove()
        }
        self.place(place)
        let app = launch(largeText: largeText, with: edition, and: own.use)
        // The favorites can be below the edge.
        let first = NSPredicate(format: "label IN {'Favorites', 'Start hike'}")
        XCTAssertTrue(
            app.descendants(matching: .any).matching(first).firstMatch.waitForExistence(timeout: 20),
            app.debugDescription)
        // Further down as long as nobody knows where the hiker is. A watch that was asked before knows it already.
        let known = NSPredicate(format: "label == 'Start hike' OR label CONTAINS 'mi away'")
        if !app.buttons.matching(known).firstMatch.waitForExistence(timeout: 8) {
            reach(app.buttons.matching(identifier: "Show the nearest first"), in: app, isFar: true).tap()
            app.swipeDown(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
        return app
    }

    private func button(_ name: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name))
    }

    func testAFavoriteRouteIsStartedWithoutTheIPhone() throws { try startFavorite() }
    func testAFavoriteRouteIsStartedWithLargeText() throws { try startFavorite(largeText: true) }

    private func startFavorite(largeText: Bool = false) throws {
        func picture(_ name: String) { self.picture(name + (largeText ? "-large" : "")) }
        let app = try open(at: Self.onTrail, largeText: largeText)
        // At the trailhead that trail stays on top.
        allow(in: app, standingAt: Self.onTrail) { app.buttons["Start hike"].firstMatch.exists }
        sleep(1)
        picture("own-start")
        reach(app.descendants(matching: .any).matching(identifier: "Favorites"), in: app)
        picture("own-favorites")
        let row = reach(button("Morning walk", in: app), in: app)
        // It was looked at by now.
        let checked = NSPredicate(format: "label CONTAINS 'About' AND label CONTAINS 'You’re here'")
        expectation(for: checked, evaluatedWith: row)
        waitForExpectations(timeout: 20)
        XCTAssertFalse(row.label.contains("Checking closures"), row.label)
        picture("own-favorite-route")
        row.tap()
        let notice = app.descendants(matching: .any)["notice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(notice.label.hasPrefix("No closure listed"), notice.label)
        XCTAssertTrue(app.staticTexts["You’re here"].exists, app.debugDescription)
        sleep(1)
        picture("route")
        reach(app.buttons.matching(identifier: "Start hike"), in: app).tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 6) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On ", in: app)
        walk(Array(Self.trail.prefix(5)))
        XCTAssertTrue(face(app).label.contains("left"), face(app).label)
        picture("on-the-route")
        endAnyHike(app)
    }

    /// The name of the trail that comes next is on the screen, also with large text.
    func testARouteTurnsOntoAnotherTrail() throws { try turnOnto() }
    func testARouteTurnsOntoAnotherTrailWithLargeText() throws { try turnOnto(largeText: true) }

    private func turnOnto(largeText: Bool = false) throws {
        endAnyHike(launch())
        let way = Self.ontoAnother
        let (edition, own) = (
            try TestEdition(), try TestOwnList(trails: [], starred: [("Along the power line", way)], walked: [])
        )
        addTeardownBlock { @MainActor in
            edition.remove()
            own.remove()
        }
        place(way[0])
        let app = launch(largeText: largeText, with: edition, and: own.use)
        allow(in: app, standingAt: way[0]) { isSorted(app) }
        reach(app.descendants(matching: .any).matching(identifier: "Favorites"), in: app)
        reach(button("Along the power line", in: app), in: app).tap()
        let notice = app.descendants(matching: .any)["notice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 20), app.debugDescription)
        reach(app.buttons.matching(identifier: "Start hike"), in: app).tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 6) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: way[0]) { face(app).exists }
        stand(at: way[0], untilFaceSays: "On ", in: app)
        walk(Array(way[...7]))
        stand(at: way[7], untilFaceSays: "left onto Trail 3", in: app)
        picture("turn-onto" + (largeText ? "-large" : ""))
        endAnyHike(app)
    }

    /// It stays in the list and says why nobody is led along it. A route without a star is one tap further.
    func testAClosedRouteAndTheOtherRoutes() throws {
        // Far from any trailhead they are on top.
        let detroit: Place = (42.3400, -83.0500)
        let app = try open(at: detroit)
        let away = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Morning walk' AND label CONTAINS 'mi away'"))
        allow(in: app, standingAt: detroit) { away.firstMatch.exists }
        sleep(1)
        picture("own-start-far")
        let closed = reach(button("Over the bridge", in: app), in: app)
        expectation(for: NSPredicate(format: "label CONTAINS 'Closed part'"), evaluatedWith: closed)
        waitForExpectations(timeout: 20)
        picture("own-closed-route")
        closed.tap()
        let notice = app.descendants(matching: .any)["notice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(notice.label.hasPrefix("Closed part on this route"), notice.label)
        XCTAssertTrue(notice.label.contains("Change the route on your iPhone"), notice.label)
        picture("closed-route")
        reach(app.buttons.matching(identifier: "Find another trail"), in: app)
        XCTAssertFalse(app.buttons["Start hike"].exists)
        app.swipeUp()
        sleep(1)
        picture("closed-route-map")
        app.navigationBars.buttons.firstMatch.tap()
        reach(app.buttons.matching(identifier: "your-routes"), in: app).tap()
        XCTAssertTrue(app.staticTexts["Your other routes"].waitForExistence(timeout: 5), app.debugDescription)
        sleep(2)
        picture("your-routes")
        reach(button("Behind the barn", in: app), in: app).tap()
        let own = app.descendants(matching: .any)["own-way"].firstMatch
        XCTAssertTrue(own.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(own.label.hasPrefix("Your own way"), own.label)
        sleep(1)
        picture("own-way-route")
        for _ in 0..<5 { app.swipeUp() }
        sleep(1)
        picture("own-way-map")
    }
}
