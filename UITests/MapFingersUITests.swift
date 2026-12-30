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
    func testATurnedMapFollowsTheFingers() throws { try zoomTurned(by: 60) }
    func testAMapTurnedTheOtherWayDoesToo() throws { try zoomTurned(by: -60) }

    private func zoomTurned(by turn: Double) throws {
        let app = try appWithTrails()
        app.launchArguments = ["-colors", "light"]
        app.launch()
        endAnyHike(in: app)
        showAllOfMichigan(in: app)
        sheet(in: app).swipeDown()
        sleep(1)
        let place = CGPoint(x: app.frame.midX, y: app.frame.height * 0.4)
        Fingers.move(Fingers.pinch(at: place, from: 200, to: 220, turn: turn, takes: 0.5), for: self)
        sleep(1)
        XCTAssertEqual(app.buttons["Compass"].firstMatch.value as? String, "Turned")
        func pinch(from: Double, to: Double) {
            Fingers.move(Fingers.pinch(at: place, from: from, to: to, takes: 0.7, rests: 0.4), for: self)
            sleep(1)
        }
        // Its line is shorter than its words at first, and not after this.
        let scale = app.descendants(matching: .any)["scale"].firstMatch
        for _ in 0..<3 { pinch(from: 120, to: 180) }
        XCTAssertEqual(scale.label, "Scale: 50\u{a0}miles")
        let line = scale.frame.width
        // Three times one and a half, less what two fingers move before it is a pinch.
        XCTAssertEqual(line, 82, accuracy: 6)
        pinch(from: 180, to: 140)
        XCTAssertEqual(scale.label, "Scale: 50\u{a0}miles")
        XCTAssertEqual(scale.frame.width / line, 140 / 180, accuracy: 0.1)
    }

    /// At its limits MapLibre let go of the hiker, and the app didn't know: the dot walked off the map.
    func testAtItsLimitsTheMapStaysWithTheHiker() throws {
        place(Self.onTrail)
        // North up only for this test, as `false`. A tap on the compass would be remembered for the ones after it. With the way
        // they walk up, they would stand elsewhere on the map after a jump.
        let app = try appWithTrails(["-turnsWithMe", "<66616c7365>"])
        launchToHike(app)
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        XCTAssertEqual(app.buttons["Compass"].firstMatch.value as? String, "North is up")
        let place = CGPoint(x: app.frame.midX, y: app.frame.height * 0.4)
        for _ in 0..<6 { Fingers.move(Fingers.pinch(at: place, from: 330, to: 60, takes: 0.4), for: self) }
        sleep(2)
        let before = try you(in: app)
        // About 60 miles, more than 30 points on this map.
        for second in 0..<6 {
            self.place((Self.onTrail.latitude + (second.isMultiple(of: 2) ? 0.0002 : 0), Self.onTrail.longitude - 1.2))
            sleep(1)
        }
        let after = try you(in: app)
        keepPicture(of: app, "All of Michigan during a hike")
        // The map went with them, so the sign of the parking is on the right of them now. It is as blue as they are.
        XCTAssertGreaterThan(after.x, before.x + 5, "From \(before) to \(after)")
        endAnyHike(in: app)
    }

    /// Where the map couldn't go as far as two fingers wanted, it stayed behind when they went along together.
    func testAtTheEdgeOfTheStateTheMapGoesAlongWithTwoFingers() throws {
        // The middle of the map can go no farther east than about here.
        place((45, -82.14))
        let app = try appWithTrails()
        app.launchArguments = ["-colors", "light"]
        // With it the map would begin near them, and nothing would lead there.
        takeLocationAway(from: app)
        app.launch()
        endAnyHike(in: app)
        app.buttons["Go to where you are"].firstMatch.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
            .firstMatch
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        sleep(3)
        if sheet(in: app).exists { sheet(in: app).swipeDown() }
        sleep(1)
        let before = try you(in: app)
        // From farther out it could go less far.
        Fingers.move(
            Fingers.pinch(
                at: before, toward: CGPoint(x: before.x, y: before.y - 120), from: 260, to: 200, takes: 0.6, rests: 0.4),
            for: self)
        sleep(1)
        let after = try you(in: app)
        keepPicture(of: app, "The edge of the state between two fingers")
        XCTAssertEqual(after.y - before.y, -120, accuracy: 15)
        XCTAssertGreaterThan(after.x, before.x + 5, "The map went on beyond the edge")
    }

    /// The middle of all that is blue: the hiker, and the parking where they were.
    private func you(in app: XCUIApplication) throws -> CGPoint {
        let part = CGRect(x: 0, y: 100, width: app.frame.width, height: app.frame.height * 0.5)
        let blue = try pixels(of: app.screenshot().image, in: part).enumerated().filter { _, pixel in
            let parts = [0, 8, 16].map { Int(pixel >> $0 & 0xFF) }
            return zip(parts, [0x0A, 0x47, 0xA9]).allSatisfy { abs($0 - $1) < 24 }
        }
        XCTAssertGreaterThan(blue.count, 50, "No dot")
        let (width, count) = (Int(part.width), max(blue.count, 1))
        return CGPoint(
            x: Double(blue.map { $0.offset % width }.reduce(0, +)) / Double(count),
            y: Double(blue.map { $0.offset / width }.reduce(0, +)) / Double(count) + part.minY)
    }
}
