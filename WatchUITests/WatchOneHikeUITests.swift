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

    // MARK: Closed since the hike began

    /// The iPhone has older trails than the watch, and knows of nothing closed. It goes towards what the watch does know.
    func testAClosedPartThatOnlyTheWatchKnows() { walkToWhatOnlyTheWatchKnows() }
    func testAClosedPartThatOnlyTheWatchKnowsWithLargeText() { walkToWhatOnlyTheWatchKnows(largeText: true) }

    private func walkToWhatOnlyTheWatchKnows(largeText: Bool = false) {
        let on: [Place] = [
            (45.117328, -84.377537), (45.1172, -84.377422), (45.117047, -84.377285), (45.116789, -84.377112),
        ]
        let way = (Self.towardsClosed[16...] + on).map { "\($0.latitude),\($0.longitude)" }.joined(separator: " ")
        let app = follow(
            "high-country-pathway", ["-otherWalks", way], standingAt: Self.towardsClosed[16], largeText: largeText)
        let says = NSPredicate(format: "identifier == 'face' AND label CONTAINS[c] 'closed'")
        XCTAssertTrue(
            app.descendants(matching: .any).matching(says).firstMatch.waitForExistence(timeout: 150), face(app).label)
        picture("one-hike-closed-warning" + (largeText ? "-large" : ""))
        let isOn = NSPredicate(format: "identifier == 'face' AND label BEGINSWITH 'This part is closed'")
        XCTAssertTrue(
            app.descendants(matching: .any).matching(isOn).firstMatch.waitForExistence(timeout: 180), face(app).label)
        sleep(1)
        picture("one-hike-closed" + (largeText ? "-large" : ""))
        sleep(7)
        picture("one-hike-closed-later" + (largeText ? "-large" : ""))
        endAnyHike(launch())
    }

    /// Closed from end to end, or somewhere on it: there is nothing to come near to, so it is told at once.
    func testATrailThatTheWatchKnowsIsClosed() throws { try tellsAtOnce(isWhole: true) }
    func testATrailThatTheWatchKnowsIsClosedWithLargeText() throws { try tellsAtOnce(isWhole: true, largeText: true) }
    func testAPartThatNobodyCanPlace() throws { try tellsAtOnce(isWhole: false) }
    func testAPartThatNobodyCanPlaceWithLargeText() throws { try tellsAtOnce(isWhole: false, largeText: true) }

    private func tellsAtOnce(isWhole: Bool, largeText: Bool = false) throws {
        let id = "cedar-run-nature-trail"
        let edition = try TestEdition(closedSince: isWhole ? [id] : [], closedSomewhereSince: isWhole ? [] : [id])
        defer { edition.remove() }
        let app = follow(id, standingAt: Self.onTrail, largeText: largeText, with: edition)
        let name = (isWhole ? "one-hike-all-closed" : "one-hike-closed-somewhere") + (largeText ? "-large" : "")
        let says = NSPredicate(format: "identifier == 'face' AND label CONTAINS[c] 'closed'")
        XCTAssertTrue(
            app.descendants(matching: .any).matching(says).firstMatch.waitForExistence(timeout: 30), face(app).label)
        picture(name)
        if !isWhole {
            openButtons(app)
            let note = app.descendants(matching: .any).matching(identifier: "closed-somewhere")
            XCTAssertTrue(note.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertEqual(
                note.firstMatch.label,
                "A part of this trail is closed. We can’t show where on the map. Follow the signs there.")
            readAll(note.firstMatch, in: app, picture: name + "-note")
        }
        endAnyHike(launch(with: edition))
    }

    /// A hike that the iPhone begins, with older trails.
    private func follow(
        _ trail: String, _ extra: [String] = [], standingAt place: Place, largeText: Bool = false,
        with edition: TestEdition? = nil
    ) -> XCUIApplication {
        self.place(place)
        var app = launch(with: edition)
        endAnyHike(app)
        app.terminate()
        let warnings = #"{"dark":false,"rain":false,"battery":false}"#.utf8.map { String(format: "%02x", $0) }.joined()
        app = launch(
            ["-warnings", "<\(warnings)>", "-otherDevice", "begins", "-otherTrail", trail, "-otherIsOlder", "YES"]
                + extra,
            largeText: largeText, with: edition)
        let allow = app.buttons["Allow"].firstMatch
        XCTAssertTrue(face(app).waitForExistence(timeout: 45) || allow.exists)
        if allow.waitForExistence(timeout: 4) {
            tap("Allow", in: app)
            var quiet = 0
            self.allow(in: app, standingAt: place) {
                quiet = face(app).exists && face(app).isHittable ? quiet + 1 : 0
                return quiet > 10
            }
        }
        return app
    }

    /// Who still walks with the hike is asked before it ends.
    func testEndedOnTheIPhoneLongAgo() {
        let app = isAskedLongAfterTheEnd()
        picture("one-hike-ended-long-ago")
        tap("End hike", in: app)
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 15))
        tap("Done", in: app)
    }

    /// A warning that comes behind the question has all of its time once the question is gone, and doesn't answer it.
    func testAWarningWaitsForTheQuestion() {
        let app = isAskedLongAfterTheEnd()
        // Long enough to be off the trail, and then for longer than the warning lasts.
        for second in 0..<40 {
            place((Self.offTrail.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.offTrail.longitude))
            sleep(1)
        }
        XCTAssertTrue(app.staticTexts["Still hiking?"].exists, app.debugDescription)
        picture("one-hike-question-over-a-warning")
        reach(app.buttons.matching(identifier: "Keep hiking"), in: app).tap()
        usleep(1_200_000)
        XCTAssertTrue(isAllAmber(), "The warning is over, and nobody has seen it")
        picture("one-hike-warning-after-the-question")
        XCTAssertTrue(face(app).label.hasPrefix("Off the trail"), face(app).label)
        sleep(8)
        XCTAssertFalse(isAllAmber())
        endAnyHike(app)
    }

    /// Whether the ground of the screen is amber, and not only its edge.
    private func isAllAmber() -> Bool {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return false }
        var pixels = [UInt8](repeating: 0, count: 4 * 10 * 10)
        let context = CGContext(
            data: &pixels, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 40,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: 10, height: 10))
        // Left of the words, half way down.
        let at = 4 * (5 * 10 + 1)
        return pixels[at] > 200 && (150...220).contains(pixels[at + 1]) && pixels[at + 2] < 100
    }

    private func isAskedLongAfterTheEnd() -> XCUIApplication {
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
        return app
    }
}
