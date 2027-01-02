import XCTest

/// The Action button of an Apple Watch Ultra. No test can press it, so a button on the screen sends what watchOS would.
@MainActor
final class WatchActionButtonUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private static let button = ["-hasActionButtonOnScreen", "YES"]
    /// Near its parking, where the only trail around begins.
    private static var trailhead: Place { trail[11] }

    private func press(_ app: XCUIApplication) { app.buttons["action-button-in-tests"].firstMatch.tap() }

    /// With nothing left for watchOS to ask, and no hike under way.
    private func opened(at place: Place, largeText: Bool = false, with edition: TestEdition? = nil) -> XCUIApplication {
        self.place(place)
        endAnyHike(launch())
        let app = launch(Self.button, largeText: largeText, with: edition)
        XCTAssertTrue(app.buttons["action-button-in-tests"].firstMatch.waitForExistence(timeout: 20))
        if app.buttons["Show the nearest first"].exists {
            app.buttons["Show the nearest first"].tap()
            allow(in: app, standingAt: place) { !app.buttons["Show the nearest first"].exists }
        }
        return app
    }

    private func answerWhatWatchOSAsks(_ app: XCUIApplication, at place: Place) {
        if app.buttons["Allow and start"].waitForExistence(timeout: 8) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: place) { face(app).exists }
    }

    func testStartsAHikeAndLeadsBack() throws {
        let begin = Self.trailhead
        let app = opened(at: begin)
        // From wherever the app was left.
        reach(app.buttons.matching(identifier: "open-map"), in: app).tap()
        XCTAssertTrue(map(app).waitForExistence(timeout: 10))
        place(begin)
        press(app)
        answerWhatWatchOSAsks(app, at: begin)
        stand(at: begin, untilFaceSays: "On the trail", in: app)
        walk(Array(Self.trail[4...11].reversed()))

        // From another page.
        turnPage(app, down: true)
        press(app)
        stand(at: Self.trail[4], untilFaceSays: "to the start", in: app)
        XCTAssertTrue(face(app).isHittable)
        picture("action-way-back")
        // It leads already, and goes on with that.
        press(app)
        sleep(2)
        XCTAssertTrue(face(app).label.contains("to the start"), face(app).label)
        openButtons(app)
        XCTAssertTrue(app.buttons["Keep hiking"].exists)

        tap("Pause", in: app)
        stand(at: Self.trail[4], untilFaceSays: "Paused", in: app)
        press(app)
        sleep(2)
        XCTAssertTrue(face(app).label.hasPrefix("Paused"), face(app).label)
        tap("Keep hiking", in: app)
        stand(at: Self.trail[4], untilFaceSays: "to the start", in: app)

        endAnyHike(app)
    }

    func testSaysWhatIsKnownFirst() throws { try asks(largeText: false) }
    func testSaysWhatIsKnownFirstWithLargeText() throws { try asks(largeText: true) }

    private func asks(largeText: Bool) throws {
        let edition = try TestEdition(
            doubted: ["cedar-run-nature-trail": "No record that we use shows all of this land as public"])
        defer { edition.remove() }
        let app = opened(at: Self.trailhead, largeText: largeText, with: edition)
        place(Self.trailhead)
        press(app)
        XCTAssertTrue(app.staticTexts["May be private"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        let end = largeText ? "-large" : ""
        picture("action-asks\(end)")
        let last = app.staticTexts["Posted signs come first, even off the trail on the map."].firstMatch
        reach(app.buttons.matching(identifier: "Not now"), in: app)
        XCTAssertTrue(last.exists)
        picture("action-asks-end\(end)")
        tap("Not now", in: app)
        XCTAssertFalse(face(app).exists)
    }

    /// Four trails begin at this parking.
    func testLeavesTheChoiceToTheHiker() {
        let several: Place = (44.92567, -84.31351)
        let app = opened(at: several)
        reach(app.buttons.matching(identifier: "About the data"), in: app, isFar: true).tap()
        XCTAssertTrue(app.staticTexts["About the data"].firstMatch.waitForExistence(timeout: 5))
        place(several)
        press(app)
        let trailhead = app.descendants(matching: .any)["trailhead"].firstMatch
        for _ in 0..<20 where !(trailhead.exists && trailhead.isHittable) { sleep(1) }
        XCTAssertTrue(trailhead.isHittable, app.debugDescription)
        XCTAssertFalse(face(app).exists)
        picture("action-choose")
    }
}
