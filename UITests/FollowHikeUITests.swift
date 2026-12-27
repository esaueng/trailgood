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

    private func open(_ hike: String, in app: XCUIApplication) {
        app.buttons["Search"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(hike)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", hike)).firstMatch.tap()
    }

    private func place(_ point: (Double, Double)) {
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: point.0, longitude: point.1), altitude: 180,
                horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: .now))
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
