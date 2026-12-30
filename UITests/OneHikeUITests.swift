import XCTest

/// A hike that is on the iPhone and the watch at once. A stand-in in the app takes the part of the watch, as a simulator can't
/// lose contact on time.
@MainActor
final class OneHikeUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private func line(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["other-device"].firstMatch
    }

    private func wait(for words: String, in app: XCUIApplication, seconds: Double) {
        let says = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'other-device' AND label CONTAINS %@", words))
        XCTAssertTrue(
            says.firstMatch.waitForExistence(timeout: seconds), line(app).exists ? line(app).label : "No line")
    }

    func testAHikeThatBeganOnTheWatch() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        takeLocationAway(from: app)
        launchToHike(app)
        endAnyHike(in: app)
        app.terminate()

        // The hike's screen comes up by itself, and nothing is asked.
        app.launchArguments = [
            "-otherDevice", "begins", "-otherTrail", "cedar-run-nature-trail", "-otherLeaves", "60",
        ]
        launchToHike(app)
        XCTAssertTrue(app.staticTexts["status"].waitForTheTrails())
        wait(for: "Recorded on your Apple Watch", in: app, seconds: 5)
        // Nothing that was asked there. Only what iOS wants to know, and first what for.
        XCTAssertFalse(app.buttons["Allow and start"].exists)
        if app.buttons["Allow"].firstMatch.waitForExistence(timeout: 4) {
            keepPicture(of: app, "Before iOS asks")
            app.buttons["Allow"].firstMatch.tap()
            let prompts = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            var quiet = 0
            while quiet < 5 {
                quiet += 1
                for name in ["Allow While Using App", "Allow"] where prompts[name].exists {
                    prompts[name].tap()
                    quiet = 0
                }
                place(Self.onTrail)
                sleep(1)
            }
        }
        XCTAssertTrue(app.staticTexts["On the trail"].waitForExistence(timeout: 10))
        XCTAssertTrue(figure("left", in: app).waitForExistence(timeout: 10))
        sleep(8)
        keepPicture(of: app, "Recorded on the watch")

        // The watch takes a break when the iPhone says so.
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.staticTexts["Paused"].waitForExistence(timeout: 6))
        wait(for: "Recorded on your Apple Watch", in: app, seconds: 2)
        keepPicture(of: app, "Paused on both")
        app.buttons["Keep hiking"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 6))

        // The watch is gone, and the iPhone goes on by itself.
        wait(for: "Your iPhone records now.", in: app, seconds: 150)
        XCTAssertTrue(line(app).label.hasPrefix("No contact with your Apple Watch since"), line(app).label)
        stand(at: Self.trail[7], until: "On the trail", in: app)
        keepPicture(of: app, "No contact with the watch")

        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["End hike"].waitForExistence(timeout: 5))
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cedar Run Nature Trail'"))
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
    }

    // MARK: Closed since the hike began

    /// The watch has older trails than the iPhone, and knows of nothing closed. It goes towards what the iPhone does know.
    func testAClosedPartThatOnlyTheIPhoneKnows() throws { try walkToWhatOnlyTheIPhoneKnows("light") }
    func testAClosedPartThatOnlyTheIPhoneKnowsInDarkColors() throws { try walkToWhatOnlyTheIPhoneKnows("dark") }

    private func walkToWhatOnlyTheIPhoneKnows(_ colors: String) throws {
        let way = [
            (45.117872, -84.379038),
            (45.117794, -84.378912), (45.117745, -84.378668), (45.117627, -84.378335), (45.117597, -84.378212),
            (45.1176, -84.378072), (45.117509, -84.377718), (45.117328, -84.377537), (45.1172, -84.377422),
            (45.117047, -84.377285), (45.116789, -84.377112),
        ]
        let app = try follow(
            "high-country-pathway", ["-otherWalks", way.map { "\($0.0),\($0.1)" }.joined(separator: " ")],
            at: way[0], edition: TestEdition(), colors)
        XCTAssertTrue(app.staticTexts["On the trail"].waitForExistence(timeout: 20))
        let near = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Closed part'"))
        XCTAssertTrue(near.firstMatch.waitForExistence(timeout: 90), app.debugDescription)
        sleep(2)
        keepPicture(of: app, "Closed part that only the iPhone knows, \(colors)")
        XCTAssertTrue(app.staticTexts["This part is closed"].waitForExistence(timeout: 200), app.debugDescription)
        sleep(2)
        keepPicture(of: app, "On that closed part, \(colors)")
        endAnyHike(in: app)
    }

    /// There is nothing to come near to, so it is told at once.
    func testAPartThatNobodyCanPlace() throws { try tellsOfAPartWithoutAPlace("light") }
    func testAPartThatNobodyCanPlaceInDarkColors() throws { try tellsOfAPartWithoutAPlace("dark") }

    private func tellsOfAPartWithoutAPlace(_ colors: String) throws {
        let id = "cedar-run-nature-trail"
        let app = try follow(id, at: Self.onTrail, edition: TestEdition(closedSomewhereSince: [id]), colors)
        let words = "A part of this trail is closed. We can’t show where on the map. Follow the signs there."
        XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 20), app.debugDescription)
        keepPicture(of: app, "Closed somewhere since the hike began, \(colors)")
        endAnyHike(in: app)
    }

    /// Closed from end to end.
    func testATrailThatTheIPhoneKnowsIsClosed() throws { try tellsOfAClosedTrail("light") }
    func testATrailThatTheIPhoneKnowsIsClosedInDarkColors() throws { try tellsOfAClosedTrail("dark") }

    private func tellsOfAClosedTrail(_ colors: String) throws {
        let id = "cedar-run-nature-trail"
        let app = try follow(id, at: Self.onTrail, edition: TestEdition(closedSince: [id]), colors)
        let closed = app.staticTexts.matching(
            NSPredicate(format: "identifier == 'status' AND label CONTAINS[c] 'closed'"))
        XCTAssertTrue(closed.firstMatch.waitForExistence(timeout: 20), app.staticTexts["status"].label)
        keepPicture(of: app, "Closed as a whole since the hike began, \(colors)")
        endAnyHike(in: app)
    }

    /// A hike that the watch begins, with older trails.
    private func follow(
        _ trail: String, _ extra: [String] = [], at place: Place, edition: TestEdition, _ colors: String
    ) throws -> XCUIApplication {
        addTeardownBlock { @MainActor in
            edition.remove()
        }
        self.place(place)
        let app = edition.app()
        allowWhatIsAsked()
        launchToHike(app)
        endAnyHike(in: app)
        app.terminate()
        app.launchArguments =
            ["-otherDevice", "begins", "-otherTrail", trail, "-otherIsOlder", "YES", "-colors", colors] + extra
        launchToHike(app)
        XCTAssertTrue(app.staticTexts["status"].waitForTheTrails())
        if app.buttons["Allow"].firstMatch.waitForExistence(timeout: 4) {
            app.buttons["Allow"].firstMatch.tap()
            let prompts = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            var quiet = 0
            while quiet < 5 {
                quiet += 1
                for name in ["Allow While Using App", "Allow"] where prompts[name].exists {
                    prompts[name].tap()
                    quiet = 0
                }
                self.place(place)
                sleep(1)
            }
        }
        return app
    }

    /// Who still walks with the hike is asked before it ends.
    func testEndedOnTheWatchLongAgo() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        endAnyHike(in: app)
        app.terminate()
        app.launchArguments = [
            "-otherDevice", "begins", "-otherTrail", "cedar-run-nature-trail", "-otherLeaves", "15", "-otherEnds", "85",
        ]
        launchToHike(app)
        wait(for: "Your iPhone records now.", in: app, seconds: 150)
        let asks = app.staticTexts["Still hiking?"]
        for _ in 0..<4 where !asks.exists {
            walk(Self.trail)
            if !asks.exists { walk(Self.trail.reversed()) }
        }
        XCTAssertTrue(asks.waitForExistence(timeout: 20))
        keepPicture(of: app, "Ended on the watch long ago")
        app.buttons["Keep hiking"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        endAnyHike(in: app)
    }
}
