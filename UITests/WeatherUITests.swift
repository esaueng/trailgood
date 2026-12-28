import XCTest

/// The weather on Find and on a trail's page, and the rain map, from files that a test makes.
@MainActor
final class WeatherUITests: XCTestCase {
    /// East of the middle that `TestWeather` divides the rain at.
    private static let here: Place = (44.646303, -83.296375)

    override func setUp() async throws { continueAfterFailure = false }

    private func edition(_ weather: TestWeather? = nil) throws -> TestEdition {
        let edition = try TestEdition()
        addTeardownBlock { @MainActor in edition.remove() }
        if let weather { try edition.set(weather) }
        return edition
    }

    private func launch(_ app: XCUIApplication) {
        allowWhatIsAsked()
        app.launch()
        endAnyHike(in: app)
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
    }

    /// Nothing may change its hour in the middle of a test.
    private func skipTheEndOfTheHour() throws {
        try XCTSkipIf(Calendar.current.component(.minute, from: .now) > 56, "The hour would end during the test.")
    }

    private func words(_ start: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func clock(_ hours: Int) -> String {
        let hour = Calendar.current.dateInterval(of: .hour, for: .now)!.start
        return hour.addingTimeInterval(Double(hours) * 3600).formatted(.dateTime.hour())
    }

    func testFindSaysTheWeatherInOneLine() throws {
        try skipTheEndOfTheHour()
        var weather = TestWeather()
        weather.chance = { $0 >= 3 ? 80 : 0 }
        let app = try edition(weather).app()
        launch(app)
        pullUp(in: app)
        let line = app.buttons["weather-line"]
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        XCTAssertEqual(line.label, "41 degrees, rain from about \(clock(3)), in the middle of this map")
        XCTAssertTrue(words("Forecast from ", in: app).exists)
        // Between how many trails there are and the list.
        XCTAssertGreaterThan(line.frame.minY, app.staticTexts["found"].firstMatch.frame.minY)
        line.tap()
        XCTAssertTrue(app.sliders["rain-time"].waitForExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertEqual(sheet(in: app).value as? String, "Half")
    }

    func testOutOnTheLakeItIsTheWeatherOfTheNearestTrail() throws {
        var weather = TestWeather()
        // Lake Michigan and Wisconsin. No trail is there.
        weather.hasForecast = { $0 > 44 || $1 > -87 }
        let app = try edition(weather).app()
        let west: Place = (43.05, -87.5)
        place(west)
        launch(app)
        letItKnowWhere(app, at: west)
        sleep(2)
        pullUp(in: app)
        let line = app.buttons["weather-line"]
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        XCTAssertTrue(line.wait(for: \.isOfATrail, toEqual: true, timeout: 10), line.label)
        XCTAssertTrue(words("Forecast from ", in: app).label.hasSuffix(", at the first trail here"))
        XCTAssertFalse(words("There’s no forecast", in: app).exists)
        let picture = XCTAttachment(screenshot: app.screenshot())
        (picture.name, picture.lifetime) = ("Find with the lake in the middle", .keepAlways)
        add(picture)
    }

    func testTheRainMapSaysWhatIsWhereYouAre() throws {
        try skipTheEndOfTheHour()
        var weather = TestWeather()
        weather.rain = { hour, isWest in isWest ? 0 : hour == 0 ? 0 : hour < 6 ? 2 : 3 }
        let edition = try edition(weather)
        place(Self.here)
        let app = edition.app()
        launch(app)
        letItKnowWhere(app, at: Self.here)
        app.buttons["Rain map"].firstMatch.tap()
        // First what the radar saw, with its time.
        XCTAssertTrue(words("Radar, ", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(words("Dry where you are, seen at ", in: app).waitForExistence(timeout: 5))
        let time = app.sliders["rain-time"]
        XCTAssertTrue(time.isHittable)
        // Within reach of a thumb.
        XCTAssertGreaterThan(time.frame.midY, app.frame.height * 0.6)
        time.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(app.staticTexts["Heavy rain where you are"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Play"].exists)
        XCTAssertTrue((time.value as? String)?.contains("Heavy rain where you are") == true, "\(time.value ?? "")")
        let from = words("Forecast from ", in: app)
        XCTAssertTrue(from.exists && from.label.hasSuffix("Made from NOAA data."), from.label)
        XCTAssertTrue(app.descendants(matching: .any)["rain-legend"].exists)

        // Without a signal it is all there, from the last time.
        app.terminate()
        try edition.set("offline", true)
        try edition.setWeather(offline: true)
        launch(app)
        app.buttons["Rain map"].firstMatch.tap()
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        time.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(words("Heavy rain ", in: app).waitForExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 5))
    }

    /// It stops where it ends, and a tap stops it before.
    func testTheRainMapPlaysOnce() throws {
        let app = try edition(.front).app()
        launch(app)
        app.buttons["Rain map"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5))
        let time = app.sliders["rain-time"]
        let value = time.value as? String
        sleep(2)
        XCTAssertEqual(time.value as? String, value)
        app.buttons["Play"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 40))
        XCTAssertTrue((time.value as? String)?.hasPrefix(clock(12)) == true, "\(time.value ?? "")")
    }

    func testATrailSaysItsWeatherAndTheAlert() throws {
        try skipTheEndOfTheHour()
        let app = try edition(.front).app()
        launch(app)
        open("Norway Ridge Pathway", in: app)
        let caution = app.staticTexts.matching(identifier: "caution").matching(
            NSPredicate(format: "label BEGINSWITH 'Winter Weather Advisory'")).firstMatch
        XCTAssertTrue(caution.waitForExistence(timeout: 10))
        // What is closed comes first, always.
        XCTAssertLessThan(notice("No closure listed", in: app).frame.maxY, caution.frame.minY)
        let line = app.staticTexts["trail-weather-line"]
        scroll(to: line, in: app)
        XCTAssertTrue(line.label.hasPrefix("39°, rain "), line.label)
        // In its own words, with who said it, over the line.
        let alert = app.staticTexts["alert"].firstMatch
        XCTAssertTrue(alert.label.contains("From NWS Gaylord MI, sent "), alert.label)
        XCTAssertTrue(alert.label.contains("Trails and boardwalks can be icy."), alert.label)
        XCTAssertLessThan(alert.frame.maxY, line.frame.minY)
        XCTAssertTrue(words("Forecast from ", in: app).exists)
        XCTAssertTrue(words("Now, 39 degrees", in: app).exists)

        let map = app.buttons["Rain map"].firstMatch
        scroll(to: map, in: app)
        map.tap()
        let words = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' at Norway Ridge Pathway'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
    }

    /// The hiker's own route, or a friend's, is no less a hike.
    func testARouteSaysTheAlertToo() throws {
        try skipTheEndOfTheHour()
        let app = try edition(.front).app()
        launch(app)
        try openAFriendsRoute(in: app)
        let caution = app.staticTexts.matching(identifier: "caution").matching(
            NSPredicate(format: "label BEGINSWITH 'Winter Weather Advisory'")).firstMatch
        XCTAssertTrue(caution.waitForExistence(timeout: 10))
        let line = app.staticTexts["trail-weather-line"]
        scroll(to: line, in: app)
        // The rain begins in two hours, and this walk takes five minutes.
        XCTAssertEqual(line.label, "39°, partly cloudy.")
    }

    func testOldWeatherSaysSo() throws {
        var weather = TestWeather()
        weather.hoursOld = 13
        let app = try edition(weather).app()
        launch(app)
        pullUp(in: app)
        XCTAssertTrue(words("Old forecast, from ", in: app).waitForExistence(timeout: 20))
        go(to: "find", in: app)
        app.buttons["tab-find"].firstMatch.tap()
        app.buttons["Rain map"].firstMatch.tap()
        XCTAssertTrue(app.sliders["rain-time"].waitForExistence(timeout: 5))
        XCTAssertTrue(words("Old forecast, from ", in: app).exists)
    }

    func testWithoutWeatherItSaysWhatToDo() throws {
        let app = try edition().app()
        launch(app)
        app.buttons["Rain map"].firstMatch.tap()
        XCTAssertTrue(words("No rain map on this iPhone yet.", in: app).waitForExistence(timeout: 10))
        app.buttons["Look for newer weather"].tap()
        XCTAssertTrue(app.staticTexts["There’s no newer weather right now. Try again later."].waitForExistence(timeout: 10))
        open("Norway Ridge Pathway", in: app)
        let nothing = words("No weather on this iPhone yet.", in: app)
        XCTAssertTrue(nothing.waitForExistence(timeout: 10))
    }
}

extension XCUIElement {
    fileprivate var isOfATrail: Bool { label.hasSuffix(", at the first trail in the list") }
}
