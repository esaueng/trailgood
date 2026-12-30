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
}
