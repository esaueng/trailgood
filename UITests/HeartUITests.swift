import XCTest

/// The heart rate: of a finished hike out of Apple Health, and during a hike from the watch, which is a stand-in here.
@MainActor
final class HeartUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private func offer(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Show heart rate'")).firstMatch
    }
    private func chart(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["heart-chart"].firstMatch
    }
    private func choice(_ app: XCUIApplication) -> XCUIElement { app.switches["Show heart rate"] }

    private func openHealth(in app: XCUIApplication) {
        openSettings("Apple Health", in: app)
        scroll(to: choice(app), in: app)
    }

    private func flip(_ choice: XCUIElement) {
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }

    /// Offered once, shown when wanted, and all gone when it is turned off in Settings.
    func testIsShownOnceWantedAndGoneWhenTurnedOff() throws {
        let edition = try editionWithAHike()
        // As if nobody had ever chosen on this iPhone. That holds for the first start only.
        var app = edition.app(["-hasWatch", "YES", "-heartRates", "all", "-showsHeartRate", setting("")])
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        scroll(to: offer(app), in: app)
        XCTAssertFalse(chart(app).exists)
        offer(app).tap()
        XCTAssertTrue(chart(app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(offer(app).exists)
        XCTAssertNotNil(
            chart(app).label.firstMatch(of: /Between \d+ and \d+ beats a minute, highest after/), chart(app).label)
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label MATCHES 'Average [0-9]+ beats a minute'")).firstMatch
                .exists)

        app.terminate()
        app = edition.app(["-hasWatch", "YES", "-heartRates", "all"])
        app.launch()
        openTheHike(in: app)
        XCTAssertTrue(chart(app).waitForExistence(timeout: 10))
        closePages(in: app)
        openHealth(in: app)
        XCTAssertEqual(choice(app).value as? String, "1")
        flip(choice(app))
        XCTAssertTrue(choice(app).wait(for: \.isOff, toEqual: true, timeout: 5))
        closePages(in: app)
        openTheHike(in: app)
        sleep(2)
        XCTAssertFalse(chart(app).exists || offer(app).exists || app.staticTexts["Heart rate"].exists)
    }

    /// Without a watch there is nothing to offer. Settings still has it, as something else can measure it too.
    func testIsNotOfferedWithoutAWatch() throws {
        let app = try editionWithAHike().app(["-heartRates", "all", "-showsHeartRate", setting("")])
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        sleep(2)
        XCTAssertFalse(offer(app).exists || chart(app).exists)
        closePages(in: app)
        openHealth(in: app)
        XCTAssertEqual(choice(app).value as? String, "0")
    }

    /// Apple's own question, for the heart rate and nothing else. When it isn't allowed Apple doesn't say so, and neither does
    /// the app claim it.
    func testApplesQuestionIsAboutTheHeartRateOnly() throws {
        let edition = try editionWithAHike()
        let app = edition.app(["-hasWatch", "YES", "-showsHeartRate", setting("")])
        app.resetAuthorizationStatus(for: .health)
        sleep(2)
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        // Nothing has asked so far.
        XCTAssertFalse(app.navigationBars["Health Access"].exists)
        scroll(to: offer(app), in: app)
        offer(app).tap()
        XCTAssertTrue(app.navigationBars["Health Access"].waitForExistence(timeout: 10))
        sleep(1)
        keepPicture(of: app, "Apple asks for the heart rate")
        XCTAssertEqual(app.tables.switches.count, 1, app.tables.debugDescription)
        XCTAssertTrue(app.tables.staticTexts["Heart Rate"].exists, app.tables.debugDescription)
        app.tables.firstMatch.swipeUp()
        sleep(1)
        app.buttons["Don’t Allow"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        let nothing = app.staticTexts["Apple Health shows TrailGood no heart rate for this hike."]
        XCTAssertTrue(nothing.waitForExistence(timeout: 10), app.debugDescription)
        keepPicture(of: app, "No heart rate from Apple Health")
        // Saving hikes there is another question, which is still to come.
        closePages(in: app)
        openSettings("Apple Health", in: app)
        XCTAssertEqual(app.switches["Save hikes to Apple Health"].value as? String, "0")
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'isn’t allowed to save'")).firstMatch.exists)
    }

    /// The number of the watch, and nothing once that is old.
    func testDuringAHikeItComesFromTheWatch() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        endAnyHike(in: app)
        app.terminate()
        app.launchArguments = [
            "-otherDevice", "begins", "-otherTrail", "cedar-run-nature-trail", "-otherHeart", "128", "-otherHeartFor",
            "60",
        ]
        launchToHike(app)
        XCTAssertTrue(app.staticTexts["status"].waitForTheTrails())
        if app.buttons["Allow"].firstMatch.waitForExistence(timeout: 4) {
            app.buttons["Allow"].firstMatch.tap()
            allowWhatIsAsked()
        }
        raiseTheSheet(in: app)
        let heart = app.staticTexts["heart-now"].firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(heart.label, "Heart rate, 128 beats a minute")
        scroll(to: heart, in: app)
        keepPicture(of: app, "Heart rate during a hike")
        // The watch still says where the hiker is, but no heart rate any more.
        XCTAssertTrue(heart.wait(for: \.label, toEqual: "Heart rate not known now", timeout: 150), heart.label)
        keepPicture(of: app, "Heart rate during a hike, not known")
        endAnyHike(in: app)
    }
}

extension XCUIElement {
    fileprivate var isOff: Bool { value as? String == "0" }
}
