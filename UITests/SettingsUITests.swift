import XCTest

/// Settings and the pages under it. Each test leaves everything as it was, as the simulator keeps it for the next one.
@MainActor
final class SettingsUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testUnitsChangeEverywhere() throws {
        let app = try launched()
        openSettings("Units", in: app)
        let example = app.descendants(matching: .any)["units-example"].firstMatch
        addTeardownBlock { @MainActor in
            for name in ["Miles, feet", "Minutes a mile", "°F"] where app.buttons[name].exists {
                app.buttons[name].tap()
            }
        }
        app.buttons["Km, meters"].tap()
        app.buttons["°C"].tap()
        XCTAssertTrue(app.buttons["Km, meters"].isSelected && !app.buttons["Miles, feet"].isSelected)
        XCTAssertTrue(app.buttons["Minutes a km"].exists)
        XCTAssertTrue(example.label.contains("4.7") && example.label.contains("18"), example.label)
        // The other pages, and after a restart too.
        app.terminate()
        app.launch()
        openSettings("Your pace", in: app)
        XCTAssertTrue(pace(in: app).label.contains("km"), pace(in: app).label)
        app.buttons["Back to Settings"].tap()
        press("Units", in: app)
        app.buttons["Miles, feet"].tap()
        app.buttons["°F"].tap()
        XCTAssertTrue(app.buttons["Minutes a mile"].waitForExistence(timeout: 5))
        XCTAssertTrue(example.label.contains("2.9") && example.label.contains("64"), example.label)
    }

    /// The buttons at the top of a page are still found after it was scrolled and another page was on top of it.
    func testThePageUnderAnotherCanBeLeft() throws {
        let app = try launched()
        openSettings(in: app)
        press("About and sources", in: app)
        press("Licenses and thanks", in: app)
        app.buttons["Close"].firstMatch.tap()
        sleep(1)
        func leave(_ button: String, to screen: String) {
            let way = app.buttons[button].firstMatch
            for _ in 0..<6 where way.frame.minY < sheet(in: app).frame.minY {
                app.swipeDown()
                sleep(1)
            }
            XCTAssertTrue(way.isHittable, "“\(button)” isn’t found")
            way.tap()
            XCTAssertTrue(app.staticTexts[screen].firstMatch.waitForExistence(timeout: 5), screen)
            sleep(1)
        }
        leave("Back to Settings", to: "Colors")
        leave("Close", to: "Hikes")
        XCTAssertTrue(app.buttons["tab-hikes"].firstMatch.isHittable)
    }

    /// Three pictures, one of them chosen, and it stays.
    func testPicksTheHikeScreenOfTheWatch() throws {
        let app = try appWithTrails()
        // A simulator has none.
        app.launchArguments += ["-hasWatch", "YES"]
        app.launch()
        openSettings("Apple Watch", in: app)
        let ring = app.buttons["Ring"].firstMatch
        XCTAssertTrue(ring.waitForExistence(timeout: 5))
        scroll(to: ring, in: app)
        addTeardownBlock { @MainActor in if ring.exists { ring.tap() } }
        XCTAssertTrue(ring.isSelected)
        app.buttons["Big number"].tap()
        XCTAssertTrue(app.buttons["Big number"].isSelected && !ring.isSelected)
        let shot = XCTAttachment(screenshot: app.screenshot())
        (shot.name, shot.lifetime) = ("hike-screen", .keepAlways)
        add(shot)
        // It says what only one kind of watch has.
        let button = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Only on Apple Watch Ultra.'"))
        scroll(to: button.firstMatch, in: app)
        let words = XCTAttachment(screenshot: app.screenshot())
        (words.name, words.lifetime) = ("action-button", .keepAlways)
        add(words)
        app.terminate()
        app.launch()
        openSettings("Apple Watch", in: app)
        XCTAssertTrue(ring.waitForExistence(timeout: 5))
        scroll(to: ring, in: app)
        XCTAssertTrue(app.buttons["Big number"].isSelected && !ring.isSelected)
        ring.tap()
        XCTAssertTrue(ring.isSelected)
    }

    func testChoosesTheWarnings() throws {
        let app = try launched()
        openSettings("Warnings and safety", in: app)
        let dark = app.switches["It gets dark before I’m back"]
        XCTAssertEqual(dark.value as? String, "1")
        // Nobody can turn off what is always said.
        XCTAssertTrue(app.staticTexts["A closed part is ahead, Always"].exists)
        XCTAssertFalse(app.switches["A closed part is ahead"].exists)
        turn(dark)
        XCTAssertTrue(dark.wait(for: \.isOn, toEqual: false, timeout: 5))
        app.terminate()
        app.launch()
        openSettings("Warnings and safety", in: app)
        XCTAssertEqual(dark.value as? String, "0")
        turn(dark)
        XCTAssertTrue(dark.wait(for: \.isOn, toEqual: true, timeout: 5))

        scroll(to: app.buttons["Try a warning"], in: app)
        app.buttons["Try a warning"].tap()
        // It may ask first whether it can warn.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let tried = app.descendants(matching: .any)["tried"].firstMatch
        XCTAssertTrue(tried.waitForExistence(timeout: 10))
        XCTAssertTrue(tried.waitForNonExistence(timeout: 15))
    }

    func testSetsThePaceByHand() throws {
        let app = try launched()
        openSettings("Your pace", in: app)
        let slider = app.sliders.firstMatch
        XCTAssertFalse(slider.exists)
        app.buttons["Set it myself"].tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 0.9)
        sleep(1)
        let mine = pace(in: app).label
        slider.adjust(toNormalizedSliderPosition: 0.2)
        sleep(1)
        XCTAssertNotEqual(pace(in: app).label, mine)
        let slow = pace(in: app).label
        app.terminate()
        app.launch()
        openSettings("Your pace", in: app)
        XCTAssertEqual(pace(in: app).label, slow)
        XCTAssertTrue(app.buttons["Set it myself"].isSelected)
        app.buttons["Automatic"].tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
        XCTAssertNotEqual(pace(in: app).label, slow)
    }

    func testKeepsWhatIsTurnedOnAndOff() throws {
        let app = try launched()
        openSettings(in: app)
        let names = ["Turn the map with me", "Keep the screen on"]
        let before = names.map { name in
            scroll(to: app.switches[name], in: app)
            let was = app.switches[name].isOn
            turn(app.switches[name])
            XCTAssertTrue(app.switches[name].wait(for: \.isOn, toEqual: !was, timeout: 5), name)
            return was
        }
        app.terminate()
        app.launch()
        openSettings(in: app)
        for (name, was) in zip(names, before) {
            scroll(to: app.switches[name], in: app)
            XCTAssertEqual(app.switches[name].isOn, !was, name)
            turn(app.switches[name])
            XCTAssertTrue(app.switches[name].wait(for: \.isOn, toEqual: was, timeout: 5), name)
        }
    }

    func testSavesAndDeletesAllHikes() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        walk(Array(Self.trail))
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
        let hikes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cedar Run Nature Trail'"))
        XCTAssertTrue(hikes.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["No hikes yet. A hike shows up here when you finish it."].exists)

        openSettings("Your data", in: app)
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save all hikes as files'")).firstMatch
        scroll(to: save, in: app)
        save.tap()
        XCTAssertTrue(app.buttons["Save or share the files"].waitForExistence(timeout: 20))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Save or share the files"].waitForNonExistence(timeout: 5))

        // Nothing goes before the answer.
        let delete = app.buttons["Delete all hikes"]
        scroll(to: delete, in: app)
        delete.tap()
        XCTAssertTrue(app.buttons["Keep them"].waitForExistence(timeout: 5))
        app.buttons["Keep them"].tap()
        XCTAssertTrue(app.buttons["Keep them"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(delete.exists)
        delete.tap()
        XCTAssertTrue(app.buttons["Keep them"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        let result = app.staticTexts["data-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 20))
        XCTAssertTrue(result.label.contains("deleted."), result.label)
        XCTAssertFalse(delete.exists || save.exists)
        go(to: "hikes", in: app)
        XCTAssertFalse(hikes.firstMatch.exists)
        XCTAssertTrue(
            app.staticTexts["No hikes yet. A hike shows up here when you finish it."].waitForExistence(timeout: 5))
    }

    /// All of it is in the app, so it has to work with no connection.
    func testHelpAndLicensesAreInTheApp() throws {
        let edition = try TestEdition()
        addTeardownBlock { @MainActor in edition.remove() }
        try edition.set("offline", true)
        let app = edition.app()
        app.launch()
        openSettings("Help", in: app)
        let question = app.buttons["Does “No closure listed” mean the trail is open?"]
        let answer = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No. It means that our source'"))
            .firstMatch
        XCTAssertFalse(answer.exists)
        scroll(to: question, in: app)
        question.tap()
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        question.tap()
        XCTAssertTrue(answer.waitForNonExistence(timeout: 5))

        app.buttons["Back to Settings"].tap()
        press("About and sources", in: app)
        let code = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Source code'")).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        scroll(to: code, in: app)
        XCTAssertTrue(code.isHittable)
        press("Licenses and thanks", in: app)
        let parts = [
            ("MadeGood", "Apache License"), ("MapLibre Native", "Redistribution"),
            ("National Park", "SIL OPEN FONT LICENSE"), ("Noto Sans", "SIL OPEN FONT LICENSE"),
        ]
        for (name, words) in parts {
            let show = app.buttons["Show the license of \(name)"]
            XCTAssertTrue(show.waitForExistence(timeout: 5), name)
            scroll(to: show, in: app)
            let license = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words))
            let before = license.count
            show.tap()
            XCTAssertTrue(show.waitForNonExistence(timeout: 5), name)
            XCTAssertEqual(license.count, before + 1, name)
        }
        let marks = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'are trademarks of Apple Inc.'"))
            .firstMatch
        scroll(to: marks, in: app)
        XCTAssertTrue(marks.isHittable)
        keepPicture(of: app, "Names of others")
        // Back the way it came.
        closePages(in: app)
        XCTAssertTrue(app.staticTexts["Hikes"].exists)
    }

    // MARK: Steps

    private func launched() throws -> XCUIApplication {
        let app = try appWithTrails()
        app.launch()
        return app
    }

    private func pace(in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["pace"].firstMatch }
}

@MainActor
extension XCTestCase {
    /// Settings, and a page under it.
    func openSettings(_ page: String? = nil, in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["tab-hikes"].firstMatch.waitForExistence(timeout: 20))
        go(to: "hikes", in: app)
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Colors"].waitForExistence(timeout: 5))
        sleep(1)
        if let page { press(page, in: app) }
    }

    /// A line that opens a page. It also says how that is now.
    func press(_ line: String, in app: XCUIApplication) {
        let button = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", line, line + ", "))
            .firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), line)
        scroll(to: button, in: app)
        button.tap()
        sleep(1)
    }

    /// Closer on the map of Find than the rough map goes, around the hiker, until the map of the region is offered.
    func lookCloser(at spot: Place, in app: XCUIApplication) {
        letItKnowWhere(app, at: spot)
        let offer = app.descendants(matching: .any)["map-offer"].firstMatch
        for _ in 0..<4 where !offer.waitForExistence(timeout: 5) {
            app.descendants(matching: .any)["map"].firstMatch.pinch(withScale: 2.5, velocity: 2)
        }
        XCTAssertTrue(offer.exists, "No map is offered")
    }

    /// The words of a switch don't turn it.
    func turn(_ toggle: XCUIElement) {
        // At the very bottom of the screen iOS keeps the taps for itself.
        let app = XCUIApplication()
        for _ in 0..<3 where toggle.frame.maxY > app.frame.maxY - 34 {
            app.scrollViews.firstMatch.swipeUp(velocity: .slow)
            sleep(1)
        }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }
}

extension XCUIElement {
    var isOn: Bool { value as? String == "1" }
}
