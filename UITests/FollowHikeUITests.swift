import CoreLocation
import XCTest

/// The whole flow with simulated GPS: pick a hike, follow it, leave the trail, get cut off, finish.
@MainActor
final class FollowHikeUITests: XCTestCase {
    /// A point on the Cedar Run Nature Trail, and one off it.
    private static let onTrail = (44.647874, -83.296318)
    private static let offTrail = (44.6465, -83.2985)

    override func setUp() async throws { continueAfterFailure = false }

    func testFollowsAHikeFromStartToSaved() throws {
        place(Self.onTrail)
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .location)
        // Without this XCTest answers the location and notification prompts with Don’t Allow.
        addUIInterruptionMonitor(withDescription: "Permission") { alert in
            for name in ["Allow While Using App", "Allow"] where alert.buttons[name].exists {
                alert.buttons[name].tap()
                return true
            }
            return false
        }
        app.launch()
        // A failed run can leave a hike open, which the app rightly goes on with.
        if app.buttons["End hike"].waitForExistence(timeout: 2) { endHike(in: app) }

        // Nothing asks for the location until the hiker does.
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
        app.buttons["Show the nearest first"].tap()
        let near = app.staticTexts["Hikes near you"]
        for second in 0..<20 where !near.exists {
            place((Self.onTrail.0 + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.1))
            app.staticTexts["Hikes"].firstMatch.tap()
            _ = near.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(near.exists)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'mi' AND label CONTAINS ','")).firstMatch
        XCTAssertTrue(row.label.hasPrefix("Cedar Run Nature Trail"), row.label)
        XCTAssertTrue(row.label.contains("You’re here"), row.label)
        row.tap()

        // There, so there is no way to drive to.
        XCTAssertTrue(app.staticTexts["No closure listed"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Directions to the parking"].exists)
        app.buttons["Start hike"].tap()
        // Only the first time.
        if app.buttons["Allow and start"].waitForExistence(timeout: 2) { app.buttons["Allow and start"].tap() }
        allowPermissions(in: app)

        stand(at: Self.onTrail, until: "On the trail", in: app)
        stand(at: Self.offTrail, until: "Off the trail", in: app)

        // The app is killed mid-hike and goes on where it was.
        app.terminate()
        app.launch()
        stand(at: Self.offTrail, until: "Off the trail", in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)

        endHike(in: app)
        XCTAssertTrue(app.buttons["My hikes"].waitForExistence(timeout: 5))
        app.buttons["My hikes"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cedar Run Nature Trail'"))
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
        let count = saved.count
        saved.firstMatch.tap()
        XCTAssertTrue(app.buttons["Share GPX"].waitForExistence(timeout: 5))

        app.buttons["Delete this hike"].tap()
        app.buttons["Keep it"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForNonExistence(timeout: 5))
        app.buttons["Delete this hike"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["My hikes"].waitForExistence(timeout: 5))
        XCTAssertEqual(saved.count, count - 1)
    }

    /// The app learns only now where the hiker is, and that is not at the trail.
    func testAFirstHikeIsNotStartedFromHome() {
        place(Self.onTrail)
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        open("Norway Ridge Pathway", in: app)
        app.buttons["Start hike"].tap()
        XCTAssertTrue(app.buttons["Allow and start"].waitForExistence(timeout: 5))
        app.buttons["Allow and start"].tap()
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.tap()
        let far = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'You’re ' AND label ENDSWITH 'away'"))
        for second in 0..<10 where !far.firstMatch.exists {
            place((Self.onTrail.0 + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.1))
            sleep(1)
        }
        XCTAssertTrue(far.firstMatch.exists)
        XCTAssertFalse(app.staticTexts["status"].exists)
    }

    /// The first place can be too rough to tell how far away the trail is, and then no hike starts yet. Runs before the
    /// others, as they leave a better place behind.
    func testABetterPlaceIsWaitedFor() throws {
        place(Self.onTrail, accuracy: 100_000)
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        open("Norway Ridge Pathway", in: app)
        app.buttons["Start hike"].tap()
        XCTAssertTrue(app.buttons["Allow and start"].waitForExistence(timeout: 5))
        app.buttons["Allow and start"].tap()
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.tap()
        let far = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'You’re ' AND label ENDSWITH 'away'"))
        if far.firstMatch.waitForExistence(timeout: 1) {
            throw XCTSkip("The simulator still knows a better place from before.")
        }
        for second in 0..<3 {
            place((Self.onTrail.0 + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.1), accuracy: 100_000)
            sleep(1)
        }
        XCTAssertTrue(app.buttons["Finding you"].exists)
        for second in 0..<10 where !far.firstMatch.exists {
            place((Self.onTrail.0 + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.1))
            sleep(1)
        }
        XCTAssertTrue(far.firstMatch.exists)
        XCTAssertFalse(app.staticTexts["status"].exists)
    }

    /// GPS can take minutes, so a hike starts without it. Once the app knows that this was too early, it says so.
    func testAHikeStartedTooFarAwayIsNotKept() throws {
        XCUIDevice.shared.location = nil
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        open("Norway Ridge Pathway", in: app)
        app.buttons["Start hike"].tap()
        XCTAssertTrue(app.buttons["Allow and start"].waitForExistence(timeout: 5))
        app.buttons["Allow and start"].tap()
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.tap()
        guard app.buttons["Finding you"].waitForExistence(timeout: 3) else {
            throw XCTSkip("The simulator still knows a location from before. This needs one that never had any.")
        }

        // Going back takes it back.
        app.navigationBars.buttons.firstMatch.tap()
        let status = app.staticTexts["status"]
        XCTAssertFalse(status.waitForExistence(timeout: 12))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Norway Ridge'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
        app.buttons["Start hike"].tap()
        // Asked once more where the notifications weren't allowed yet.
        if app.buttons["Allow and start"].waitForExistence(timeout: 12) { app.buttons["Allow and start"].tap() }
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertEqual(status.label, "Finding you")

        let stop = app.buttons["Stop this hike"]
        for second in 0..<20 where !stop.exists {
            place((Self.onTrail.0 + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.1))
            sleep(1)
        }
        XCTAssertTrue(stop.exists)
        stop.tap()
        XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        app.buttons["My hikes"].tap()
        XCTAssertTrue(app.staticTexts["My hikes"].waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Norway Ridge'")).firstMatch.exists)
    }

    func testAClosedHikeCannotBeStarted() {
        let app = XCUIApplication()
        app.launch()
        open("Chippewa Hills Pathway", in: app)
        XCTAssertTrue(app.staticTexts["Closed"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start hike"].exists)
        XCTAssertFalse(app.buttons["Directions to the parking"].exists)
        app.buttons["Find another hike"].tap()
        XCTAssertTrue(app.buttons["Under 1 hour"].waitForExistence(timeout: 5))
    }

    func testAsksBeforeStartingAPartlyClosedHike() {
        let app = XCUIApplication()
        app.launch()
        open("High Country Pathway", in: app)
        XCTAssertTrue(app.staticTexts["Partly closed: 0.3\u{00A0}mi"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Directions to the parking"].exists)
        app.buttons["Start hike"].tap()
        // Too far away or partly closed: both ask first, and neither starts by itself.
        let notNow = app.buttons["Not now"]
        XCTAssertTrue(notNow.waitForExistence(timeout: 5))
        notNow.tap()
        XCTAssertTrue(notNow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Start hike"].exists)
    }

    func testChoosesTheColors() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        for (choice, isDark) in [("Dark", true), ("Light", false)] {
            app.buttons[choice].tap()
            XCTAssertTrue(app.buttons[choice].isSelected)
            sleep(1)
            XCTAssertEqual(brightness() < 0.5, isDark, choice)
        }
        // Kept for the next time, and what the iPhone does comes back.
        app.buttons["Dark"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Dark"].waitForExistence(timeout: 5))
        XCTAssertLessThan(brightness(), 0.5)
        app.buttons["Same as the iPhone"].tap()
        XCTAssertTrue(app.buttons["Same as the iPhone"].isSelected)
    }

    /// Of the whole screen, from 0 to 1.
    private func brightness() -> Double {
        var pixel: UInt8 = 0
        guard let image = XCUIScreen.main.screenshot().image.cgImage,
            let context = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return 0.5 }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(pixel) / 255
    }

    private func open(_ hike: String, in app: XCUIApplication) {
        app.buttons["Search"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(hike)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", hike)).firstMatch.tap()
    }

    private func place(_ point: (Double, Double), accuracy: Double = 5) {
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: point.0, longitude: point.1), altitude: 180,
                horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: .now))
    }

    private func endHike(in app: XCUIApplication) {
        app.buttons["End hike"].firstMatch.tap()
        app.buttons["End and save"].firstMatch.tap()
    }

    /// XCTest only looks for a prompt when it is about to touch the app.
    private func allowPermissions(in app: XCUIApplication) {
        let status = app.staticTexts["status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        for _ in 0..<3 {
            status.tap()
            _ = app.alerts.firstMatch.waitForExistence(timeout: 1)
        }
    }

    /// Sends a fix a second from around `point`, as a phone does, until the app shows `label`.
    private func stand(at point: (Double, Double), until label: String, in app: XCUIApplication) {
        let status = app.staticTexts["status"]
        for second in 0..<40 {
            place((point.0 + (second.isMultiple(of: 2) ? 0.00002 : 0), point.1))
            if status.exists, status.label == label { return }
            sleep(1)
        }
        XCTFail("Never showed “\(label)”, but “\(status.exists ? status.label : "nothing")”")
    }
}
