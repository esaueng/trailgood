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
    /// Along the Wildcat East Trail from its start. After 165 m, at `turnHere`, it turns left, and another trail goes on.
    static var turningOff: [Place] {
        [
            (44.450669, -83.516104), (44.450551, -83.516044), (44.450463, -83.515967), (44.450421, -83.515937),
            (44.450388, -83.515917), (44.450325, -83.515941), (44.450267, -83.516022), (44.450252, -83.516089),
            (44.450265, -83.516139), (44.450295, -83.516179), (44.450187, -83.51623), (44.450163, -83.516242),
            (44.450075, -83.516295), (44.44997, -83.51636), (44.449723, -83.51646), (44.449441, -83.516554),
            (44.449413, -83.516458), (44.449332, -83.5163), (44.4493, -83.516198), (44.449238, -83.515952),
            (44.449209, -83.515649), (44.449171, -83.515511), (44.448943, -83.514916),
        ]
    }
    static var turnHere: Int { 15 }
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

    /// The screen as it is, in the results of the test.
    func keepPicture(of app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        (picture.name, picture.lifetime) = (name, .keepAlways)
        add(picture)
    }

    // MARK: The bar and the sheet

    /// Closes the pages on top of a tab, for which there is the bar.
    func closePages(in app: XCUIApplication) {
        let bar = app.buttons["tab-find"].firstMatch
        for _ in 0..<4 where !bar.waitForExistence(timeout: 1) {
            let back = app.buttons["Back to Settings"].firstMatch
            (back.exists ? back : app.buttons["Close"].firstMatch).tap()
        }
        XCTAssertTrue(bar.exists)
    }

    /// Opens a part of the bar from anywhere. Find opens with the sheet low, and the others with what is on it.
    func go(to tab: String, in app: XCUIApplication) {
        closePages(in: app)
        let part = app.buttons["tab-\(tab)"].firstMatch
        if !part.isSelected { part.tap() }
        XCTAssertTrue(part.wait(for: \.isSelected, toEqual: true, timeout: 5))
        sleep(1)
    }

    func sheet(in app: XCUIApplication) -> XCUIElement { app.buttons["sheet-handle"].firstMatch }

    /// Pulls the sheet up from behind the bar with a finger: a flick stops at half, and a long way at its tallest.
    func pullUp(all: Bool = false, in app: XCUIApplication) {
        let start = app.buttons["tab-find"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 0, dy: -app.frame.height * (all ? 0.8 : 0.42))),
            withVelocity: .default, thenHoldForDuration: 0.3)
        XCTAssertTrue(sheet(in: app).waitForExistence(timeout: 5))
        sleep(1)
    }

    /// The list on Find, as much of it as fits.
    func showTheList(in app: XCUIApplication) {
        go(to: "find", in: app)
        if !sheet(in: app).exists { pullUp(all: true, in: app) }
        raiseTheSheet(in: app)
    }

    /// As high as it goes, by taps on its handle.
    func raiseTheSheet(in app: XCUIApplication) {
        for _ in 0..<4 where sheet(in: app).value as? String != "Tall" {
            sheet(in: app).tap()
            sleep(1)
        }
        XCTAssertEqual(sheet(in: app).value as? String, "Tall", "The sheet doesn’t go up")
    }

    /// Down behind the bar, with a finger on its handle.
    func lowerTheSheet(in app: XCUIApplication) {
        let handle = sheet(in: app)
        for _ in 0..<4 where handle.exists {
            handle.swipeDown()
            sleep(1)
        }
        XCTAssertFalse(handle.exists, "The sheet doesn’t go down")
    }

    /// The button with the layers on the map, and what comes next to it.
    @discardableResult
    func openTheKindsOfMap(in app: XCUIApplication) -> XCUIElement {
        let (button, kinds) = (
            app.buttons["map-kind"].firstMatch, app.descendants(matching: .any)["map-kinds"].firstMatch
        )
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        button.tap()
        XCTAssertTrue(kinds.waitForExistence(timeout: 5))
        return kinds
    }

    /// Puts the kinds of map away again.
    func closeTheKindsOfMap(in app: XCUIApplication) {
        app.buttons["map-kind"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["map-kinds"].firstMatch.waitForNonExistence(timeout: 5))
    }

    /// A setting as an argument for the app: it keeps each as JSON.
    func setting(_ json: String) -> String { "<\(json.utf8.map { String(format: "%02x", $0) }.joined())>" }

    func openTheRainMap(in app: XCUIApplication) { openTheKindsOfMap(in: app).buttons["Rain map"].firstMatch.tap() }

    /// Every trail of the state, with the sheet at half, wherever another test has left the hiker.
    func showAllOfMichigan(in app: XCUIApplication) {
        go(to: "find", in: app)
        if !sheet(in: app).exists { pullUp(in: app) }
        let (state, near) = (app.buttons["All of Michigan"].firstMatch, app.buttons["Near me"].firstMatch)
        func swipe(_ from: Double, _ to: Double) {
            let y = near.frame.midY / app.frame.height
            app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y)))
        }
        for _ in 0..<4 where state.frame.maxX > app.frame.width { swipe(0.85, 0.1) }
        state.tap()
        for _ in 0..<4 where near.frame.minX < 0 { swipe(0.15, 0.9) }
        // Until the list has followed the map.
        sleep(3)
    }

    /// The search field with this in it, on a sheet that is as high as it goes.
    func search(for words: String, in app: XCUIApplication) {
        go(to: "find", in: app)
        let field = app.textFields["search"].firstMatch
        if !field.exists { app.buttons["tab-find"].firstMatch.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        if app.buttons["Clear"].exists { app.buttons["Clear"].tap() }
        field.tap()
        field.typeText(words)
    }

    func open(_ hike: String, in app: XCUIApplication) {
        search(for: hike, in: app)
        // Not one whose name only begins like it, such as a loop of the same trail: where the hiker is can put that first.
        let name = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", hike, hike + ", ")
        let row = app.scrollViews.buttons.matching(name).firstMatch
        func scrollUp(while isAway: () -> Bool) {
            for _ in 0..<8 where isAway() {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                    forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
            }
        }
        // With the largest text it can be further down, and the list doesn't know it yet.
        if !row.waitForExistence(timeout: 10) { scrollUp { !row.exists } }
        XCTAssertTrue(row.waitForTheTrails())
        // Or it is there, but behind the keyboard.
        scrollUp { !row.isHittable }
        row.tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    }

    /// What stands first in the block about closures, such as "Closed".
    func notice(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ", "))
            .firstMatch
    }

    /// Until the main button at the bottom doesn't cover it.
    func scroll(to button: XCUIElement, in app: XCUIApplication) {
        let main = ["Directions to the parking", "Directions to the start", "Start hike"].map {
            app.buttons[$0].firstMatch
        }
        // At the bottom of a finished hike, but not where another page covers it.
        let delete = app.buttons["Delete this hike"].firstMatch
        // With the largest text a page is four screens high.
        for _ in 0..<15 {
            var bar = main.filter(\.exists).map(\.frame.minY).min() ?? .infinity
            if delete.exists, delete.isHittable, !button.exists || delete.frame != button.frame {
                bar = min(bar, delete.frame.minY)
            }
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

    /// Pulls the page until this is near its top, or the page is at its end. A swipe goes past it when the text is large.
    func bringUp(_ shown: XCUIElement, in app: XCUIApplication) {
        var before = Double.infinity
        for _ in 0..<40 {
            let top = shown.frame.minY / app.frame.height
            if (0.12...0.3).contains(top) || abs(top - before) < 0.005 { return }
            before = top
            pull(app, by: min(max(top - 0.2, -0.45), 0.45))
        }
    }

    /// Up by this share of the screen, without going on by itself.
    func pull(_ app: XCUIApplication, by share: Double) {
        let from = share > 0 ? 0.7 : 0.25
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: from)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: from - share)),
            withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
    }

    /// A file with the walk of these tests, as someone else would send it.
    func friendsRoute() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).gpx")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let points = Self.trail.map { "<trkpt lat=\"\($0.latitude)\" lon=\"\($0.longitude)\"/>" }.joined()
        let gpx = """
            <gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><name>From a friend</name>\
            <trkseg>\(points)</trkseg></trk></gpx>
            """
        try gpx.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    func openAFriendsRoute(in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try friendsRoute())
        XCTAssertTrue(app.staticTexts["From a friend"].waitForTheTrails())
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

    /// Shows it where the hiker is. The simulator can have taken the permission away in another test.
    func letItKnowWhere(_ app: XCUIApplication, at here: Place) {
        let locate = app.buttons["Go to where you are"]
        guard locate.waitForExistence(timeout: 3) else { return }
        locate.tap()
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if prompt.waitForExistence(timeout: 3) { prompt.tap() }
        for second in 0..<10 where locate.exists && locate.value as? String != "In the middle" {
            place((here.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), here.longitude))
            sleep(1)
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
    func startHike(
        in app: XCUIApplication, at start: Place = XCTestCase.onTrail, withoutItsMap: Bool = false,
        withOldClosures: Bool = false
    ) {
        // Not the one of a page under this one, which does nothing.
        app.buttons.matching(NSPredicate(format: "label == 'Start hike' AND enabled == true")).firstMatch.tap()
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
            place((start.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), start.longitude))
            quietSeconds = status.exists ? quietSeconds + 1 : 0
            for name in ["Allow While Using App", "Allow"] where prompts[name].exists {
                prompts[name].tap()
                quietSeconds = 0
            }
            sleep(1)
        }
        XCTAssertTrue(status.exists)
    }

    /// From Hikes, without a trail.
    func startAnywhere(in app: XCUIApplication, at place: Place) {
        let start = app.buttons["start-anywhere"].firstMatch
        XCTAssertTrue(start.waitForTheTrails())
        XCTAssertTrue(start.label.contains("Start a hike"), start.label)
        start.tap()
        answerBeforeAHike(in: app, at: place)
    }

    /// Only the first time there is something to ask.
    func answerBeforeAHike(in app: XCUIApplication, at place: Place) {
        let (allow, status) = (app.buttons["Allow and start"], app.staticTexts["status"])
        for _ in 0..<20 where !allow.exists && !status.exists { usleep(500_000) }
        if allow.exists {
            XCTAssertTrue(app.staticTexts["TrailGood needs your location"].exists)
            keepPicture(of: app, "Before the first hike without a trail")
            allow.tap()
        }
        let prompts = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
        var quietSeconds = 0
        // The second prompt can come a little after the hike has begun.
        for second in 0..<30 where quietSeconds < 3 {
            self.place((place.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), place.longitude))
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
        _ = app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20)
        guard app.staticTexts["status"].waitForExistence(timeout: 2) else { return }
        // It goes on with locating, so the system can ask for that. Answered by a tap on something else, that would be a no.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        // Over a hike that the watch began the app asks first, and a tap beside that only closes it.
        if app.buttons["Not now"].exists { app.buttons["Not now"].firstMatch.tap() }
        for _ in 0..<3 where !app.buttons["End hike"].exists {
            if app.buttons["Pause"].exists { app.buttons["Pause"].tap() }
            _ = app.buttons["End hike"].waitForExistence(timeout: 2)
        }
        app.buttons["End hike"].tap()
        if app.buttons["Stop without saving"].waitForExistence(timeout: 2) {
            app.buttons["Stop without saving"].tap()
        } else {
            // A hike that the watch recorded in the failed run: the app first waits for its answer.
            _ = app.buttons["Done"].waitForExistence(timeout: 10)
            app.buttons["Done"].tap()
        }
        // One of the watch only goes once that has answered, or has had time to.
        _ = app.staticTexts["status"].waitForNonExistence(timeout: 10)
    }
}

extension XCUIElement {
    /// The first thing that needs the trails of the pack joined. On a Mac the build for tests takes about 15 seconds for
    /// that, and the one for hikers about one.
    func waitForTheTrails() -> Bool { waitForExistence(timeout: 45) }
}
