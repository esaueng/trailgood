import XCTest

/// The map under real fingers, which never do only one thing.
@MainActor
final class MapFingersUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testNorthStaysUpUntilTheFingersMeanToTurn() throws {
        let app = try appWithTrails()
        app.launchArguments = ["-colors", "light"]
        app.launch()
        endAnyHike(in: app)
        showAllOfMichigan(in: app)
        sheet(in: app).swipeDown()
        sleep(1)
        let compass = app.buttons["Compass"].firstMatch
        let place = CGPoint(x: app.frame.midX, y: app.frame.height * 0.4)
        for turn in [14.0, -14] {
            Fingers.move(Fingers.pinch(at: place, from: 110, to: 210, turn: turn), for: self)
            sleep(1)
            XCTAssertEqual(compass.value as? String, "North is up", "Turned by \(turn)°")
        }
        Fingers.move(Fingers.pinch(at: place, from: 200, to: 220, turn: 70, takes: 0.5), for: self)
        sleep(1)
        XCTAssertEqual(compass.value as? String, "Turned")
        compass.tap()
        sleep(1)
        XCTAssertEqual(compass.value as? String, "North is up")
    }

    /// A map that wasn't north up went out instead of in, or not at all, because MapLibre says of it that it is much farther out
    /// than the fingers want it.
    func testATurnedMapFollowsTheFingers() throws {
        let app = try appWithTrails()
        app.launchArguments = ["-colors", "light"]
        app.launch()
        endAnyHike(in: app)
        showAllOfMichigan(in: app)
        sheet(in: app).swipeDown()
        sleep(1)
        let place = CGPoint(x: app.frame.midX, y: app.frame.height * 0.4)
        Fingers.move(Fingers.pinch(at: place, from: 200, to: 220, turn: 60, takes: 0.5), for: self)
        sleep(1)
        XCTAssertEqual(app.buttons["Compass"].firstMatch.value as? String, "Turned")
        func pinch(from: Double, to: Double) {
            // Slowly, so that it doesn't go on by itself.
            Fingers.move(Fingers.pinch(at: place, from: from, to: to, takes: 1), for: self)
            sleep(1)
        }
        // Its line is shorter than its words at first, and more than three times as long after this.
        let scale = app.descendants(matching: .any)["scale"].firstMatch
        for _ in 0..<3 { pinch(from: 120, to: 180) }
        XCTAssertEqual(scale.label, "Scale: 50\u{a0}miles")
        let line = scale.frame.width
        XCTAssertGreaterThan(line, 80, "The map stayed where it was")
        pinch(from: 180, to: 140)
        XCTAssertEqual(scale.label, "Scale: 50\u{a0}miles")
        XCTAssertEqual(scale.frame.width / line, 140 / 180, accuracy: 0.1)
    }
}
