import XCTest

/// The plain map and Mountain, and what there is to say about the height lines.
@MainActor
final class MapKindUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testTheChoiceIsKept() throws {
        let edition = try TestEdition()
        addTeardownBlock { @MainActor in edition.remove() }
        let app = edition.app()
        app.launch()
        // As the simulator keeps it for the next test.
        addTeardownBlock { @MainActor in
            app.terminate()
            app.launch()
            let button = app.buttons["map-kind"].firstMatch
            guard button.waitForExistence(timeout: 20), button.value as? String != "Map" else { return }
            self.choose("Map", in: app)
        }
        let button = app.buttons["map-kind"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        // A run that was stopped can have left the other one.
        if button.value as? String != "Map" { choose("Map", in: app) }
        XCTAssertEqual(button.value as? String, "Map")
        open("Norway Ridge Pathway", in: app)
        let kinds = openTheKindsOfMap(in: app)
        XCTAssertTrue(kinds.buttons["Map"].isSelected)
        // Rain is for all of the state, and has its place on Find.
        XCTAssertFalse(kinds.buttons["Rain map"].exists)
        kinds.buttons["Mountain"].tap()
        XCTAssertTrue(kinds.buttons["Mountain"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(words("Close up there’s a line about every 20", in: kinds).waitForExistence(timeout: 5))
        // The map puts it away, and does nothing else.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.4)).tap()
        XCTAssertTrue(kinds.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Start hike"].exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        XCTAssertEqual(button.value as? String, "Mountain")
        XCTAssertTrue(openTheKindsOfMap(in: app).buttons["Rain map"].exists)
        closeTheKindsOfMap(in: app)

        // Settings has the same choice.
        openSettings("Kind of map", in: app)
        app.buttons["Map"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Map"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.buttons["Back to Settings"].tap()
        XCTAssertTrue(words("Kind of map, Map", in: app).waitForExistence(timeout: 5) || app.buttons["Kind of map, Map"].exists)
    }

    /// The map gets a new style with each look, also when iOS takes a picture of the app in light and one in dark as it is
    /// put away. The lines of the trails that were being read for the one before ended the app.
    func testAnotherLookWhileTheTrailsAreRead() throws {
        let app = try appWithTrails(["-trailLinesPause", "10"])
        app.launch()
        openSettings(in: app)
        // Those for the dark map are read long after it is light again.
        app.buttons["Dark"].tap()
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        sleep(1)
        app.buttons["Light"].tap()
        XCTAssertTrue(app.buttons["Light"].isSelected)
        XCTAssertFalse(app.wait(for: .notRunning, timeout: 14))
        XCTAssertEqual(app.state, .runningForeground)
        app.buttons["Automatic"].tap()
    }

    /// For a map from before there were any: only the lines are fetched, and not over cellular by themselves.
    func testGetsOnlyTheHeightLines() throws {
        var edition = try TestEdition()
        addTeardownBlock { @MainActor [edition] in edition.remove() }
        (edition.mapsHaveLines, edition.pause) = (false, 1500)
        try edition.set("cellular", true)
        let app = edition.app(["-mapKind", setting(#""mountain""#), "-keepsMapsNew", setting("false")])
        app.launch()
        open("Norway Ridge Pathway", in: app)
        let kinds = openTheKindsOfMap(in: app)
        XCTAssertTrue(words("The height lines of Northeast Michigan (Alpena area) aren’t here yet.", in: kinds).waitForExistence(timeout: 5))
        let get = kinds.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Get the height lines, 1'")).firstMatch
        XCTAssertTrue(get.exists)
        get.tap()
        let progress = kinds.descendants(matching: .any)["map-progress"].firstMatch
        let waits = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label BEGINSWITH %@", "Waiting for Wi\u{2011}Fi"),
            object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [waits], timeout: 15), .completed)
        try edition.set("cellular", false)
        XCTAssertTrue(words("Close up there’s a line about every", in: kinds).waitForExistence(timeout: 30))
        // With no signal it is all there.
        app.terminate()
        try edition.set("offline", true)
        app.launch()
        open("Norway Ridge Pathway", in: app)
        XCTAssertTrue(words("Close up there’s a line about every", in: openTheKindsOfMap(in: app)).waitForExistence(timeout: 5))
    }

    func testSaysWhatIsMissing() throws {
        // Their files aren't published yet.
        let edition = try TestEdition(lines: false)
        addTeardownBlock { @MainActor in edition.remove() }
        let app = edition.app(["-mapKind", setting(#""mountain""#)])
        app.launch()
        open("Norway Ridge Pathway", in: app)
        let kinds = openTheKindsOfMap(in: app)
        XCTAssertTrue(
            words("There are no height lines for Northeast Michigan (Alpena area) yet.", in: kinds).waitForExistence(timeout: 5))
        closeTheKindsOfMap(in: app)
        closePages(in: app)
        open("Shingle Mill Pathway", in: app)
        openTheKindsOfMap(in: app)
        XCTAssertTrue(words("The hills come with the map of Straits", in: kinds).waitForExistence(timeout: 5))
        XCTAssertTrue(
            kinds.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Get the map'")).firstMatch.exists)
    }

    private func choose(_ kind: String, in app: XCUIApplication) {
        openTheKindsOfMap(in: app).buttons[kind].tap()
        closeTheKindsOfMap(in: app)
    }

    private func words(_ start: String, in element: XCUIElement) -> XCUIElement {
        element.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }
}
