import XCTest

/// A hike that is on the watch and the iPhone at once. A stand-in in the app takes the part of the iPhone.
@MainActor
final class WatchOneHikeUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testAHikeThatBeganOnTheIPhone() {
        place(Self.onTrail)
        var app = launch()
        endAnyHike(app)
        app.terminate()

        // The hike's face comes up by itself. Only what watchOS itself wants to know is asked, and only once.
        // It gets dark at another time every day.
        let warnings = #"{"dark":false,"rain":false,"battery":false}"#.utf8.map { String(format: "%02x", $0) }.joined()
        app = launch([
            "-warnings", "<\(warnings)>", "-otherDevice", "begins", "-otherTrail", "cedar-run-nature-trail",
            "-otherLeaves", "110",
        ])
        let allow = app.buttons["Allow"].firstMatch
        XCTAssertTrue(face(app).waitForExistence(timeout: 45) || allow.exists)
        if allow.waitForExistence(timeout: 4) {
            picture("one-hike-allow")
            tap("Allow", in: app)
            // The face is there all along, so it is only over once nothing has been asked for a while.
            var quiet = 0
            self.allow(in: app, standingAt: Self.onTrail) {
                quiet = face(app).exists && face(app).isHittable ? quiet + 1 : 0
                return quiet > 25
            }
        }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        picture("one-hike-face")
        openButtons(app)
        let line = app.descendants(matching: .any)["other-device"].firstMatch
        reach(app.descendants(matching: .any).matching(identifier: "other-device"), in: app)
        XCTAssertEqual(line.label, "Recorded on your iPhone")
        picture("one-hike-recorded-on-the-iphone")

        // The iPhone takes a break when the watch says so.
        reach(app.buttons.matching(identifier: "Pause"), in: app, up: true).tap()
        stand(at: Self.onTrail, untilFaceSays: "Paused", in: app)
        picture("one-hike-paused")
        tap("Keep hiking", in: app)
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)

        // The iPhone is gone, and the watch goes on by itself.
        openButtons(app)
        let alone = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'other-device' AND label ENDSWITH 'Your Apple Watch records now.'"))
        XCTAssertTrue(alone.firstMatch.waitForExistence(timeout: 200))
        reach(alone, in: app)
        picture("one-hike-no-contact")
        XCTAssertTrue(line.label.hasPrefix("No contact with your iPhone since"), line.label)
        reach(app.buttons.matching(identifier: "Pause"), in: app, up: true).tap()
        stand(at: Self.onTrail, untilFaceSays: "Paused", in: app)
        tap("End hike", in: app)
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 10))
        tap("Done", in: app)
    }

    /// Who still walks with the hike is asked before it ends.
    func testEndedOnTheIPhoneLongAgo() {
        place(Self.onTrail)
        var app = launch()
        endAnyHike(app)
        app.terminate()
        app = launch([
            "-otherDevice", "begins", "-otherTrail", "cedar-run-nature-trail", "-otherLeaves", "30", "-otherEnds", "85",
        ])
        if app.buttons["Allow"].firstMatch.waitForExistence(timeout: 30) {
            tap("Allow", in: app)
            var quiet = 0
            allow(in: app, standingAt: Self.onTrail) {
                quiet = face(app).exists && face(app).isHittable ? quiet + 1 : 0
                return quiet > 10
            }
        }
        let asks = app.staticTexts["Still hiking?"]
        for _ in 0..<6 where !asks.exists {
            walk(Self.trail)
            if !asks.exists { walk(Self.trail.reversed()) }
        }
        XCTAssertTrue(asks.waitForExistence(timeout: 20))
        picture("one-hike-ended-long-ago")
        tap("End hike", in: app)
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 15))
        tap("Done", in: app)
    }
}
