import XCTest

/// The heart rate on the numbers page. The simulator makes one up for every workout, as soon as Health lets the app read it.
@MainActor
final class WatchHeartUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testTheHeartRateIsOnTheNumbersPage() { measured(largeText: false) }
    func testTheHeartRateIsOnTheNumbersPageWithLargeText() { measured(largeText: true) }

    private func row(_ app: XCUIApplication) -> XCUIElement { row("Heart rate", app) }
    private func row(_ begin: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", begin)).firstMatch
    }

    private func openTheNumbers(_ app: XCUIApplication) {
        turnPage(app, down: true)
        turnPage(app, down: true)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'hiked'")).firstMatch.exists)
    }

    private func start(_ arguments: [String] = [], largeText: Bool) -> XCUIApplication {
        place(Self.onTrail)
        endAnyHike(launch())
        let app = launch(arguments, largeText: largeText)
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: Self.onTrail) { app.buttons["Start hike"].firstMatch.exists }
        reach(app.buttons.matching(identifier: "Start hike"), in: app).tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        return app
    }

    private func measured(largeText: Bool) {
        let end = largeText ? "-large" : ""
        let app = start(largeText: largeText)
        walk(Array(Self.trail.prefix(6)))
        openTheNumbers(app)
        XCTAssertTrue(row(app).waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertNotNil(row(app).label.wholeMatch(of: /Heart rate, \d{2,3} beats a minute/), row(app).label)
        picture("numbers-heart\(end)")
        turnPage(app, down: false)
        turnPage(app, down: false)
        stand(at: Self.offTrail, untilFaceSays: "Off the trail", in: app)
        openTheNumbers(app)
        picture("numbers-heart-warning\(end)")
        XCTAssertTrue(row(app).exists)

        // In a break nothing is measured, and the last one isn't the heart rate now for long.
        turnPage(app, down: false)
        turnPage(app, down: false)
        openButtons(app)
        tap("Pause", in: app)
        stand(at: Self.offTrail, untilFaceSays: "Paused", in: app)
        tap("Keep hiking", in: app)
        endAnyHike(app)
    }

    /// Without a workout there is no row, and nothing about it.
    func testWithoutHealthThereIsNone() {
        let app = start(["-withoutHealth", "YES"], largeText: false)
        walk(Array(Self.trail.prefix(6)))
        openTheNumbers(app)
        sleep(15)
        // The others are found the same way.
        XCTAssertTrue(row("Sunset at", app).exists)
        XCTAssertFalse(row(app).exists)
        picture("numbers-without-heart")
        endAnyHike(app)
    }
}
