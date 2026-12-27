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
        if app.buttons["End Hike"].waitForExistence(timeout: 2) { endHike(in: app) }
        app.staticTexts["Cedar Run Nature Trail"].firstMatch.tap()
        // A tap while the page slides in is lost.
        XCTAssertTrue(app.navigationBars["Cedar Run Nature Trail"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["Start Hike"].tap()
        allowPermissions(in: app)

        stand(at: Self.onTrail, until: "On the trail", in: app)
        stand(at: Self.offTrail, until: "Off the trail", in: app)

        // The app is killed mid-hike and goes on where it was.
        app.terminate()
        app.launch()
        stand(at: Self.offTrail, until: "Off the trail", in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)

        endHike(in: app)
        let saved = app.buttons["My hikes"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(app.staticTexts["Cedar Run Nature Trail"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Share GPX"].firstMatch.exists)
    }

    func testAsksBeforeStartingAClosedHike() {
        let app = XCUIApplication()
        app.launch()
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("Chippewa Hills")
        app.staticTexts["Chippewa Hills Pathway"].firstMatch.tap()
        app.buttons["Start Hike"].tap()
        let alert = app.alerts["Listed as closed"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Start Hike"].exists)
    }

    private func place(_ point: (Double, Double)) {
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: point.0, longitude: point.1), altitude: 180,
                horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: .now))
    }

    private func endHike(in app: XCUIApplication) {
        app.buttons["End Hike"].firstMatch.tap()
        app.buttons["End and Save"].firstMatch.tap()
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
