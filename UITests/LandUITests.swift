import XCTest

/// What is said of a trail on land that may be private, and that nothing is said of the others.
@MainActor
final class LandUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testSaysThatTheLandMayBePrivate() throws {
        let why = "No record that we use shows all of this land as public"
        let edition = try TestEdition(doubted: ["norway-ridge-pathway": why])
        addTeardownBlock { @MainActor in edition.remove() }
        let app = edition.app()
        app.launch()
        search(for: "Norway Ridge Pathway", in: app)
        let row = app.scrollViews.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Norway Ridge Pathway'")).firstMatch
        XCTAssertTrue(row.waitForTheTrails())
        XCTAssertTrue(row.label.contains("May be private"), row.label)
        open("Norway Ridge Pathway", in: app)
        let land = app.descendants(matching: .any)["land"].firstMatch
        XCTAssertTrue(land.waitForExistence(timeout: 5))
        XCTAssertEqual(land.label, "May be private, \(why). Follow the signs there. On the map its line has dots.")
        // It says nothing about closures, which are still said by themselves.
        XCTAssertTrue(app.descendants(matching: .any)["notice"].firstMatch.label.hasPrefix("No closure listed"))
        XCTAssertTrue(app.buttons["Start hike"].exists)
        app.buttons["Close"].firstMatch.tap()

        open("Cedar Run Nature Trail", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["notice"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(land.exists)
        let isCalledPublic = NSPredicate(format: "label CONTAINS[c] 'public'")
        XCTAssertFalse(app.staticTexts.matching(isCalledPublic).firstMatch.exists)
    }
}
