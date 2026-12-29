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
