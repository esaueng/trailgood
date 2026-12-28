import CoreLocation
import XCTest

/// Walking with simulated GPS on the Cedar Run Nature Trail.
@MainActor
extension XCTestCase {
    typealias Place = (latitude: Double, longitude: Double)

    /// The first 183 m of the trail, from one of its ends.
    static var trail: [Place] {
        [
            (44.647874, -83.296318), (44.647756, -83.296386), (44.647653, -83.296402), (44.647589, -83.29659),
            (44.647494, -83.296644), (44.647409, -83.296698), (44.647327, -83.296695), (44.647205, -83.296793),
            (44.646981, -83.296956), (44.646726, -83.296966), (44.646592, -83.296988), (44.646421, -83.297043),
        ]
    }
    static var onTrail: Place { trail[0] }
    static var offTrail: Place { (44.6465, -83.2985) }

    func place(_ place: Place, accuracy: Double = 5, course: Double = -1, speed: Double = -1) {
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude), altitude: 180,
                horizontalAccuracy: accuracy, verticalAccuracy: 5, course: course, courseAccuracy: course < 0 ? -1 : 10,
                speed: speed, speedAccuracy: speed < 0 ? -1 : 0.5, timestamp: .now))
    }

    /// Sends a fix a second from around `place`, as a phone does, until the app shows `label`, or one of `others`.
    func stand(at place: Place, until label: String, or others: [String] = [], in app: XCUIApplication) {
        let status = app.staticTexts["status"]
        for second in 0..<40 {
            self.place((place.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), place.longitude))
            if status.exists, ([label] + others).contains(status.label) { return }
            sleep(1)
        }
        XCTFail("Never showed “\(label)”, but “\(status.exists ? status.label : "nothing")”")
    }

    /// Walks from the first place to the last, fast but not as fast as a car.
    func walk(_ places: [Place], speed: Double = 4) {
        for (from, to) in zip(places, places.dropFirst()) {
            let north = (to.latitude - from.latitude) * 111_195
            let east = (to.longitude - from.longitude) * 111_195 * cos(from.latitude * .pi / 180)
            let course = (atan2(east, north) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
            let steps = max(1, Int((hypot(north, east) / speed).rounded()))
            for step in 1...steps {
                let share = Double(step) / Double(steps)
                place(
                    (
                        from.latitude + (to.latitude - from.latitude) * share,
                        from.longitude + (to.longitude - from.longitude) * share
                    ), course: course, speed: speed)
                usleep(900_000)
            }
        }
    }

    /// One of the three numbers under the map, by the words below it.
    func figure(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", ", \(name)")).firstMatch
    }

    func open(_ hike: String, in app: XCUIApplication) {
        app.buttons["Search"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(hike)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", hike)).firstMatch.tap()
    }

    /// Until the main button at the bottom doesn't cover it.
    func scroll(to button: XCUIElement, in app: XCUIApplication) {
        let main = ["Directions to the parking", "Directions to the start", "Start hike"].map { app.buttons[$0] }
        // With the largest text a page is four screens high.
        for _ in 0..<15 {
            let bar = main.filter(\.exists).map(\.frame.minY).min() ?? .infinity
            if button.isHittable, button.frame.maxY < bar { return }
            guard bar < .infinity else {
                app.scrollViews.firstMatch.swipeUp(velocity: .slow)
                continue
            }
            // From above the buttons at the bottom: they don't scroll.
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: bar - 40))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -min(bar - 160, 400))),
                withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }

    /// Without this XCTest answers the location and notification prompts with Don’t Allow.
    func allowWhatIsAsked() {
        addUIInterruptionMonitor(withDescription: "Permission") { alert in
            for name in ["Allow While Using App", "Allow"] where alert.buttons[name].exists {
                alert.buttons[name].tap()
                return true
            }
            return false
        }
    }

    /// Only while the app isn't running: one that still runs, or is just starting, could ask again right away.
    func takeLocationAway(from app: XCUIApplication) {
        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        sleep(2)
    }

    /// Without the warnings of what comes later: it gets dark at another time every day.
    func launchToHike(_ app: XCUIApplication, warnings: String = #"{"dark":false,"rain":false,"battery":false}"#) {
        let hex = warnings.utf8.map { String(format: "%02x", $0) }.joined()
        app.launchArguments += ["-warnings", "<\(hex)>"]
        app.launch()
    }

    /// From the hike's screen to the one on the trail, while standing at one of its ends.
    func startHike(in app: XCUIApplication, withoutItsMap: Bool = false, withOldClosures: Bool = false) {
        app.buttons["Start hike"].tap()
        if withOldClosures {
            // The sheet that warns has the same button as the page behind it.
            XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 10))
            app.buttons.matching(identifier: "Start hike").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        }
        if withoutItsMap {
            XCTAssertTrue(app.buttons["Start without it"].waitForExistence(timeout: 5))
            app.buttons["Start without it"].tap()
        }
        // Only the first time.
        if app.buttons["Allow and start"].waitForExistence(timeout: 2) { app.buttons["Allow and start"].tap() }
        let status = app.staticTexts["status"]
        let prompts = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
        var quietSeconds = 0
        // The second prompt can come a little after the hike has begun.
        for second in 0..<30 where quietSeconds < 3 {
            place((Self.onTrail.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.longitude))
            quietSeconds = status.exists ? quietSeconds + 1 : 0
            for name in ["Allow While Using App", "Allow"] where prompts[name].exists {
                prompts[name].tap()
                quietSeconds = 0
            }
            sleep(1)
        }
        XCTAssertTrue(status.exists)
    }

    /// A failed run can leave a hike open, which the app rightly goes on with.
    func endAnyHike(in app: XCUIApplication) {
        // Once the map is open, so is the hike.
        _ = app.buttons["Search"].firstMatch.waitForExistence(timeout: 20)
        guard app.staticTexts["status"].waitForExistence(timeout: 2) else { return }
        if app.buttons["Pause or end"].exists { app.buttons["Pause or end"].tap() }
        app.buttons["End hike"].tap()
        if app.buttons["Stop without saving"].waitForExistence(timeout: 2) {
            app.buttons["Stop without saving"].tap()
        } else {
            app.buttons["Done"].tap()
        }
    }
}

extension XCUIElement {
    /// The first thing that needs the trails of the pack joined. On a Mac the build for tests takes about 15 seconds for
    /// that, and the one for hikers about one.
    func waitForTheTrails() -> Bool { waitForExistence(timeout: 45) }
}
