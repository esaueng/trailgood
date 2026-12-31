import XCTest

/// Hiking with the watch app and simulated GPS. The places are those of the iPhone's tests.
@MainActor
extension XCTestCase {
    /// Towards the closed part of the High Country Pathway, which begins at the last place, 414 m on.
    static var towardsClosed: [Place] {
        [
            (45.119759, -84.381476), (45.119482, -84.381403), (45.11931, -84.381402), (45.119267, -84.3813),
            (45.119059, -84.381088), (45.11891, -84.380935), (45.118815, -84.380728), (45.118779, -84.380498),
            (45.118802, -84.38038), (45.11865, -84.38024), (45.118545, -84.38005), (45.118464, -84.379782),
            (45.118332, -84.37961), (45.11823, -84.379403), (45.1182, -84.379287), (45.118037, -84.3792),
            (45.117872, -84.379038), (45.117794, -84.378912), (45.117745, -84.378668), (45.117627, -84.378335),
            (45.117597, -84.378212), (45.1176, -84.378072), (45.117509, -84.377718),
        ]
    }

    /// Towards one of its signed ways around, on the same trail. Tests close that too, and then it is 28 m on.
    static var towardsDeadEnd: [Place] {
        [
            (45.107531, -84.381864), (45.10794, -84.38276), (45.10856, -84.38376), (45.108758, -84.383854),
        ]
    }

    /// - Parameters:
    ///   - largeText: The largest text a watch has in its settings.
    ///   - edition: Other trails than those in the app. Not for a hike that has to go on after the app was killed, as watchOS
    ///     then starts it without them.
    ///   - isFirstOpening: With what comes before the list of trails, as long as that wasn't answered.
    ///   - prepare: What else it gets to start with.
    func launch(
        _ extra: [String] = [], largeText: Bool = false, with edition: TestEdition? = nil,
        isFirstOpening: Bool = false, and prepare: (XCUIApplication) -> Void = { _ in }
    ) -> XCUIApplication {
        let app = XCUIApplication()
        edition?.use(in: app)
        prepare(app)
        // This also kills the one that runs. During a hike watchOS starts it again by itself, as after a crash.
        // Only the tests of the first opening want to see that.
        app.launchArguments =
            (isFirstOpening ? [] : ["-withoutFirstSteps", "YES"]) + Self.withoutDark + extra
            + (largeText ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : [])
        app.launch()
        return app
    }

    func face(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["face"].firstMatch }

    /// Without the warnings of what comes later: it gets dark at another time every day.
    private static let withoutDark = [
        "-warnings",
        "<" + #"{"dark":false,"rain":false,"battery":false}"#.utf8.map { String(format: "%02x", $0) }.joined() + ">",
    ]

    /// Sends a fix a second from around `place` until the watch says `words`.
    func stand(at place: Place, untilFaceSays words: String, in app: XCUIApplication, seconds: Int = 45) {
        let face = face(app)
        for second in 0..<seconds {
            self.place((place.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), place.longitude))
            if face.exists, face.label.contains(words) { return }
            sleep(1)
        }
        XCTFail("Never said “\(words)”, but “\(face.exists ? face.label : app.debugDescription)”")
    }

    /// The screen as it is, for `build/watch-check`.
    func picture(_ name: String) {
        let width = Int(XCUIScreen.main.screenshot().image.size.width)
        let sizes = [162: "40mm", 176: "41mm", 187: "42mm", 205: "49mm"]
        let size = sizes[width] ?? "46mm"
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(name)-\(size)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Answers what watchOS asks about the location, notifications and Health.
    func allow(in app: XCUIApplication, standingAt place: Place, until done: () -> Bool) {
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        for second in 0..<60 {
            if done() { return }
            // How much of what is in Health already the app may read.
            let much = system.cells.matching(NSPredicate(format: "label CONTAINS 'Future Data'")).firstMatch
            if much.exists {
                print("HOW MUCH", system.cells.allElementsBoundByIndex.map(\.label))
                if much.isHittable { much.tap() } else { system.swipeUp() }
            }
            self.place((place.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), place.longitude))
            for name in ["Allow While Using App", "Allow", "Review", "Continue", "Next", "Done"] {
                for asker in [app, system] {
                    // In the sheet of Health they are cells.
                    for button in [asker.buttons[name].firstMatch, asker.cells[name].firstMatch]
                    where button.exists && button.isHittable { button.tap() }
                }
            }
            // The sheet of Health: everything on, and then its button far below.
            if let sheet = [app, system].first(where: { $0.switches.firstMatch.exists }) {
                let all = sheet.switches.firstMatch
                if all.isHittable, all.value as? String == "0" { all.tap() } else { sheet.swipeUp() }
            } else if system.alerts.firstMatch.exists {
                print("ASKED", system.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label))
                // The button is below the edge.
                system.swipeUp()
            } else {
                sleep(1)
            }
        }
        picture("still-asking")
        print("ASKING", app.debugDescription, system.debugDescription)
        XCTFail("Still asking")
    }

    /// A slow drag, as MadeGood's tests do: the simulator doesn't take a quick swipe for a page.
    func turnPage(_ app: XCUIApplication, down: Bool) {
        let window = app.windows.firstMatch
        let high = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let low = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        let (from, to) = down ? (low, high) : (high, low)
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.05)
        sleep(1)
    }

    /// One swipe to the right on the hike screen, as in Apple's Workout app.
    func openButtons(_ app: XCUIApplication) {
        let window = app.windows.firstMatch
        for _ in 0..<3 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45)).press(
                forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.45)),
                withVelocity: .slow, thenHoldForDuration: 0.05)
            let end = app.buttons["End"].firstMatch
            if end.waitForExistence(timeout: 2), end.isHittable { return }
        }
        picture("no-buttons")
        XCTFail("No buttons: \(app.debugDescription)")
    }

    /// What a watch that has chosen this hike screen starts with. A test that says nothing gets the ring.
    func look(_ name: String) -> [String] {
        ["-hikeScreen", "<\("\"\(name)\"".utf8.map { String(format: "%02x", $0) }.joined())>"]
    }

    /// What a double tap of the fingers does is a button that nobody sees, right in the middle of the screen. watchOS 26 lists it all
    /// the same, before the one with the same words that can be seen. Its height is no sign of it: that of the buttons of an alert is
    /// only that of their words too.
    private func isOnlyForTheDoubleTap(_ element: XCUIElement, on screen: CGRect) -> Bool {
        guard element.elementType == .button else { return false }
        let frame = element.frame
        return abs(frame.midX - screen.midX) < 1 && abs(frame.midY - screen.midY) < 1
    }

    /// Whether a button is on the screen. The page of the buttons has the same ones, next to it.
    func shows(_ button: String, in app: XCUIApplication) -> Bool {
        let window = app.windows.firstMatch.frame
        return app.buttons.matching(identifier: button).allElementsBoundByIndex.contains {
            $0.exists && !isOnlyForTheDoubleTap($0, on: window)
                && window.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
        }
    }

    /// The list knows where the hiker is.
    func isSorted(_ app: XCUIApplication) -> Bool {
        // With large text the trail the hiker is at fills the screen, and the rows below it aren't made yet.
        (app.buttons["start-anywhere"].exists || app.buttons["trailhead"].exists)
            && !app.buttons["Show the nearest first"].exists
            && !app.buttons["Finding you"].exists
    }

    func map(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["map"].firstMatch }

    /// What VoiceOver says is on the full map.
    func sight(_ app: XCUIApplication) -> String { map(app).value as? String ?? "" }

    /// Turns the crown until the whole state is on the screen.
    func seeAll(_ app: XCUIApplication) {
        for _ in 0..<12 where sight(app) != "All of Michigan" {
            XCUIDevice.shared.rotateDigitalCrown(delta: -2)
            sleep(1)
        }
        XCTAssertEqual(sight(app), "All of Michigan")
    }

    /// Scrolls down a little at a time until it can be tapped.
    /// - Parameters:
    ///   - isFar: It is some screens down.
    ///   - up: It is above what is on the screen, and not below.
    /// - Returns: The one that can. A question can lie over a button with the same words.
    @discardableResult
    func reach(_ elements: XCUIElementQuery, in app: XCUIApplication, isFar: Bool = false, up: Bool = false)
        -> XCUIElement
    {
        // In a list it only exists once it is near.
        if isFar { for _ in 0..<25 where !elements.firstMatch.exists { app.swipeUp(velocity: .fast) } }
        let window = app.windows.firstMatch
        let screen = window.frame
        for _ in 0..<20 {
            // One that is outside the screen, or goes away at that moment, can't be asked if it can be tapped.
            let found = elements.allElementsBoundByIndex.first {
                $0.exists && !isOnlyForTheDoubleTap($0, on: screen) && $0.frame.intersects(screen)
                    && $0.frame.midY < screen.maxY - 20 && $0.isHittable
            }
            if let found { return found }
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.35 : 0.75)).press(
                forDuration: 0.05,
                thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.75 : 0.35)),
                withVelocity: .slow, thenHoldForDuration: 0.05)
        }
        picture("cannot-reach")
        XCTFail("Can’t get to \(elements)")
        return elements.firstMatch
    }

    /// Scrolls slowly over something that is said, with a picture of each part, and fails unless all of it was to be seen.
    /// With large text it can be longer than the screen.
    func readAll(_ said: XCUIElement, in app: XCUIApplication, picture name: String) {
        let window = app.windows.firstMatch
        let screen = window.frame
        // Below the clock.
        let top = screen.minY + 30
        // How far down it was seen, from its own top.
        var seen: CGFloat = 0
        var pictures = 0
        for _ in 0..<20 {
            guard said.exists else { break }
            let frame = said.frame
            let from = max(top - frame.minY, 0)
            let to = min(screen.maxY - frame.minY, frame.height)
            if to > from, from <= seen + 1 {
                // A small rest at the edge isn't worth a picture.
                if to > seen + 8 || to >= frame.height {
                    pictures += 1
                    picture(pictures == 1 ? name : "\(name)-\(pictures)")
                }
                seen = max(seen, to)
                if seen >= frame.height - 1 { return }
            }
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(
                forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                withVelocity: .slow, thenHoldForDuration: 0.1)
            sleep(1)
        }
        picture("cannot-read")
        XCTFail("Only \(seen) of \(said.exists ? said.frame.height : 0) points of it were to be seen")
    }

    func tap(_ button: String, in app: XCUIApplication) {
        let buttons = app.buttons.matching(identifier: button)
        // In a list it only exists once it is near.
        _ = buttons.firstMatch.waitForExistence(timeout: 10)
        // Until a question has come up.
        sleep(1)
        reach(buttons, in: app).tap()
    }

    /// A test that failed can leave a hike open, which the app rightly goes on with.
    func endAnyHike(_ app: XCUIApplication) {
        // The start screen. At a trailhead there is nothing else in the first view.
        let trails = app.buttons.matching(NSPredicate(format: "identifier == 'open-map' OR label == 'Start hike'"))
        // A hike a stopped test left behind long ago is asked about first.
        let old = app.buttons["End and save"]
        let isThere = NSPredicate { _, _ in
            trails.firstMatch.exists || old.exists || self.face(app).exists
        }
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isThere, object: nil)], timeout: 20)
        if old.exists {
            tap("End and save", in: app)
            _ = trails.firstMatch.waitForExistence(timeout: 20)
        }
        guard face(app).exists else { return }
        // What it had to say about that hike lies over it.
        if app.buttons["OK"].waitForExistence(timeout: 1) { tap("OK", in: app) }
        let hardly = app.staticTexts["Too short to save"]
        // Its face can offer to end the hike before the break too, but only until GPS says something else.
        if !hardly.exists, !face(app).label.hasPrefix("Paused") {
            openButtons(app)
            tap("Pause", in: app)
        }
        if !hardly.exists { tap("End hike", in: app) }
        if hardly.waitForExistence(timeout: 3) {
            // The one of the question, which lies over the one before.
            tap("End hike", in: app)
        } else {
            tap("Done", in: app)
        }
        // Whoever starts the app again right away would find the hike still there.
        _ = face(app).waitForNonExistence(timeout: 10)
        sleep(1)
    }
}
