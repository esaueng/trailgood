import XCTest

/// The whole flow with simulated GPS: pick a hike, follow it, leave the trail, get cut off, go back, finish.
@MainActor
final class FollowHikeUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testFollowsAHikeFromStartToSaved() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        takeLocationAway(from: app)
        allowWhatIsAsked()
        launchToHike(app)
        endAnyHike(in: app)

        // Nothing asks for the location until the hiker does, and then the list has the trails around them.
        go(to: "find", in: app)
        pullUp(in: app)
        let heading = app.staticTexts["found"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        let all = heading.label
        app.buttons["Near me"].tap()
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        for second in 0..<20 where heading.label == all {
            place((Self.onTrail.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.longitude))
            if prompt.exists { prompt.tap() }
            sleep(1)
        }
        XCTAssertNotEqual(heading.label, all)
        // The list is new once more when the map has come to rest.
        sleep(3)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cedar Run Nature Trail, '")).firstMatch
        for _ in 0..<12 where !(row.exists && row.isHittable && row.frame.maxY < app.frame.height * 0.85) {
            let (from, to) = (CGVector(dx: 0.6, dy: 0.75), CGVector(dx: 0.6, dy: 0.45))
            app.coordinate(withNormalizedOffset: from).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: to), withVelocity: .default,
                thenHoldForDuration: 0.2)
        }
        row.tap()

        // There, so there is no way to drive to.
        let isHere = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'you’re here'")).firstMatch
        XCTAssertTrue(isHere.waitForExistence(timeout: 5))
        XCTAssertTrue(notice("No closure listed", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Directions to the parking"].exists)
        startHike(in: app)

        let line = app.staticTexts["status-line"]
        stand(at: Self.onTrail, until: "On the trail", in: app)
        XCTAssertEqual(line.label, "You’re at the start.")
        XCTAssertFalse(app.buttons["Way back"].exists)
        walk(Array(Self.trail.dropLast(4)))
        XCTAssertEqual(app.staticTexts["status"].label, "On the trail")
        // It has only one way to walk it, so the app knows how far that still is.
        XCTAssertTrue(line.label.contains(" of ") && line.label.hasSuffix("along it."), line.label)
        XCTAssertTrue(figure("left", in: app).exists && figure("finish, about", in: app).exists)
        stand(at: Self.offTrail, until: "Off the trail", in: app)
        XCTAssertTrue(figure("hiked", in: app).exists && figure("back", in: app).exists)
        XCTAssertFalse(figure("left", in: app).exists)

        // The app is killed mid-hike and goes on where it was, on the same screen.
        app.terminate()
        launchToHike(app)
        stand(at: Self.offTrail, until: "Off the trail", in: app)
        XCTAssertTrue(app.buttons["Way back"].exists && app.buttons["Pause"].exists && figure("hiked", in: app).exists)
        XCTAssertFalse(app.buttons["tab-find"].exists)
        stand(at: Self.trail[7], until: "On the trail", in: app)

        app.buttons["Way back"].tap()
        XCTAssertTrue(app.buttons["Keep hiking"].waitForExistence(timeout: 5))
        XCTAssertTrue(line.label.hasSuffix("ft to the start."), line.label)
        XCTAssertTrue(figure("back", in: app).exists)
        app.buttons["Keep hiking"].tap()
        XCTAssertTrue(app.buttons["Way back"].waitForExistence(timeout: 5))

        // A break lasts until the hiker goes on, also when the app is killed.
        app.buttons["Pause"].tap()
        stand(at: Self.trail[7], until: "Paused", in: app)
        app.terminate()
        launchToHike(app)
        stand(at: Self.trail[7], until: "Paused", in: app)
        app.buttons["Keep hiking"].tap()
        stand(at: Self.trail[7], until: "On the trail", in: app)

        walk(Self.trail.dropLast(4).reversed())
        stand(at: Self.onTrail, until: "You’re back", in: app)
        app.buttons["Walk on"].tap()
        stand(at: Self.onTrail, until: "On the trail", in: app)

        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cedar Run Nature Trail'"))
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
        let count = saved.count
        saved.firstMatch.tap()
        // It says first what is in the file. The times are only in it with a button of their own.
        let share = app.buttons["Share"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        share.tap()
        XCTAssertTrue(app.buttons["Share the file"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Share it with the times"].exists)
        keepPicture(of: app, "Share a hike")
        app.buttons["Not now"].tap()
        XCTAssertTrue(app.buttons["Not now"].waitForNonExistence(timeout: 5))

        app.buttons["Delete this hike"].tap()
        app.buttons["Keep it"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForNonExistence(timeout: 5))
        app.buttons["Delete this hike"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
        XCTAssertEqual(saved.count, count - 1)
    }

    /// Small while all is well, large when it matters, and everything about the hike on the sheet under it.
    func testTheSheetAndTheSignOfAHike() throws {
        place(Self.onTrail)
        let app = try appWithTrails(hilly: ["cedar-run-nature-trail"])
        launchToHike(app)
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        // Long enough to be worth keeping.
        walk(Array(Self.trail.dropLast(2)))
        let (status, compass) = (app.staticTexts["status"], app.buttons["Compass"].firstMatch)
        let map = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
        XCTAssertLessThan(status.frame.height, 30)
        XCTAssertLessThan(status.frame.maxX, compass.frame.minX)
        // The map is read out once, in the words of the app.
        XCTAssertTrue(app.descendants(matching: .any)["Map of the trail and where you are"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["Map"].exists)
        // The way the hiker walks is up, until they want north there.
        XCTAssertEqual(compass.value as? String, "The way you walk is up")
        compass.tap()
        sleep(1)
        XCTAssertEqual(compass.value as? String, "North is up")
        compass.tap()
        sleep(1)
        XCTAssertEqual(compass.value as? String, "The way you walk is up")

        XCTAssertEqual(sheet(in: app).value as? String, "Low")
        XCTAssertFalse(app.staticTexts["Elevation"].isHittable)
        for _ in 0..<2 {
            sheet(in: app).tap()
            sleep(1)
        }
        XCTAssertEqual(sheet(in: app).value as? String, "Tall")
        for title in ["Elevation", "Time", "Ahead"] { XCTAssertTrue(app.staticTexts[title].isHittable, title) }
        let toGoUp = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'still to go up'")).firstMatch
        XCTAssertTrue(toGoUp.exists)
        let elevation = app.descendants(matching: .any)["elevation"].firstMatch
        XCTAssertTrue((elevation.value as? String)?.hasPrefix("You’re at about ") == true)
        XCTAssertTrue(figure("walking so far", in: app).exists && figure("average", in: app).exists)
        let next = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'End of the walk, about '"))
            .firstMatch
        XCTAssertTrue(next.exists)
        // The numbers and what is happening stay in sight.
        XCTAssertTrue(figure("left", in: app).isHittable && status.isHittable)
        keepPicture(of: app, "Pulled up")
        for _ in 0..<4 where sheet(in: app).value as? String != "Low" {
            sheet(in: app).tap()
            sleep(1)
        }

        // The bare map leaves only the numbers and the way back to the hiker, and another tap brings the rest back.
        map.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(figure("left", in: app).isHittable)
        XCTAssertFalse(status.exists || compass.exists)
        XCTAssertTrue(app.buttons["Go to where you are"].firstMatch.isHittable)
        keepPicture(of: app, "Only the numbers")
        // Also where the hiker is on it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5) && status.waitForExistence(timeout: 5))
        // So does a warning, over all of the width.
        map.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForNonExistence(timeout: 5))
        stand(at: Self.offTrail, until: "Off the trail", in: app)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(status.frame.height, 30)
        keepPicture(of: app, "Off the trail")

        // The page after it is the one that opens from Hikes later.
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        func looksRight() {
            let map = app.descendants(matching: .any)["Map of where you walked"].firstMatch
            XCTAssertTrue(map.waitForExistence(timeout: 5))
            for name in ["hiked", "walking", "up in all"] { XCTAssertTrue(figure(name, in: app).exists, name) }
            // It says so instead of making up a pace from so little.
            let short = app.buttons["This hike was too short to learn your pace from."]
            XCTAssertTrue(short.waitForExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["Pace, mile by mile"].exists)
        }
        looksRight()
        XCTAssertFalse(app.buttons["Delete this hike"].exists)
        keepPicture(of: app, "Saved")
        app.buttons["Done"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cedar Run Nature Trail'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 5))
        looksRight()
        XCTAssertFalse(app.staticTexts["Saved"].exists || app.buttons["Done"].exists)
        app.buttons["Delete this hike"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
    }

    /// With VoiceOver a page is only as high as what is in sight of it, also with the sheet at its lowest.
    func testPauseAndEndStayInSightWithVoiceOver() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        app.launchArguments += ["-asWithVoiceOver", "YES"]
        launchToHike(app)
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        func isInSight(_ name: String) -> Bool {
            let button = app.buttons[name]
            return button.waitForExistence(timeout: 5) && button.isHittable && button.frame.maxY <= app.frame.maxY
        }
        XCTAssertEqual(sheet(in: app).value as? String, "Low")
        XCTAssertTrue(isInSight("Pause"))
        app.buttons["Pause"].tap()
        XCTAssertTrue(isInSight("End hike") && isInSight("Keep hiking"))
        for stop in ["Half", "Tall", "Low"] {
            // Low is not among the stops of a tap in every state, so a finger brings it down.
            if stop == "Low" { sheet(in: app).swipeDown(velocity: .fast) } else { sheet(in: app).tap() }
            sleep(1)
            if stop == "Low", sheet(in: app).value as? String != "Low" {
                sheet(in: app).swipeDown(velocity: .fast)
                sleep(1)
            }
            XCTAssertEqual(sheet(in: app).value as? String, stop)
            XCTAssertTrue(isInSight("End hike") && isInSight("Keep hiking"), stop)
        }
        keepPicture(of: app, "Paused with VoiceOver")
        endAnyHike(in: app)
    }

    /// Off the trail that goes first, and what comes later is said under it.
    func testRainToComeIsToldDuringAHike() throws {
        let minute = Calendar.current.component(.minute, from: .now)
        try XCTSkipIf(minute > 56, "The hour of the rain would begin during the test.")
        let edition = try TestEdition()
        defer { edition.remove() }
        var weather = TestWeather()
        weather.chance = { $0 >= 1 ? 80 : 0 }
        // It is on the page of the trail, so whoever starts has seen it.
        weather.alerts = [("Flood Warning", "Rivers are high.", -2, 9)]
        try edition.set(weather)
        place(Self.onTrail)
        let app = edition.app()
        launchToHike(app, warnings: #"{"dark":false}"#)
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        // Long enough to read the alert.
        sleep(10)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        walk(Array(Self.trail.dropLast(4)))
        stand(at: Self.offTrail, until: "Off the trail", in: app)
        let line = app.staticTexts["status-line"]
        for second in 0..<40 where !line.label.contains("Rain at about") {
            XCTAssertFalse(line.label.contains("Flood"), line.label)
            place((Self.offTrail.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.offTrail.longitude))
            sleep(1)
        }
        XCTAssertTrue(line.label.contains("Rain at about"), line.label)
        XCTAssertEqual(app.staticTexts["status"].label, "Off the trail")
        endAnyHike(in: app)
    }

    /// Where its trail runs in the new ones, nobody has checked. So it goes on with those it began on.
    func testAHikeGoesOnWhenItsTrailsAreGone() throws {
        place(Self.onTrail)
        let edition = try TestEdition(daysOld: 0, daysOldInApp: 1)
        addTeardownBlock { @MainActor in edition.remove() }
        try edition.set("offline", true)
        let app = edition.app()
        allowWhatIsAsked()
        launchToHike(app)
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        app.terminate()
        try edition.updateWithoutTheOldTrails(app)
        // Nothing but the hike itself knows then where the hiker is.
        app.launchArguments += ["-withoutLocation", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        // The map goes along with them all the same.
        let isWithThem = expectation(
            for: NSPredicate(format: "value == 'In the middle'"),
            evaluatedWith: app.buttons["Go to where you are"].firstMatch)
        wait(for: [isWithThem], timeout: 10)
        stand(at: Self.trail[1], until: "On the trail", in: app)
        endAnyHike(in: app)
    }

    /// Most likely started by accident, so it isn't kept without asking, nor thrown away.
    func testAsksBeforeStoppingAHikeThatHardlyBegan() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        launchToHike(app)
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["You’ve hardly left"].waitForExistence(timeout: 5))
        // There is one behind the question too.
        app.buttons.matching(identifier: "Keep hiking").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        stand(at: Self.onTrail, until: "On the trail", in: app)
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.buttons["Stop without saving"].waitForExistence(timeout: 5))
        app.buttons["Stop without saving"].tap()
        XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Saved"].exists)
    }

    /// The app learns only now where the hiker is, and that is not at the trail.
    func testAFirstHikeIsNotStartedFromHome() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        takeLocationAway(from: app)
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
            place((Self.onTrail.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.longitude))
            sleep(1)
        }
        XCTAssertTrue(far.firstMatch.exists)
        XCTAssertFalse(app.staticTexts["status"].exists)
    }

    /// The first place can be too rough to tell how far away the trail is, and then no hike starts yet. Runs before the
    /// others, as they leave a better place behind.
    func testABetterPlaceIsWaitedFor() throws {
        place(Self.onTrail, accuracy: 100_000)
        let app = try appWithTrails()
        takeLocationAway(from: app)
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
            place(
                (Self.onTrail.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.longitude),
                accuracy: 100_000)
            sleep(1)
        }
        XCTAssertTrue(app.buttons["Finding you"].exists)
        for second in 0..<10 where !far.firstMatch.exists {
            place((Self.onTrail.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.longitude))
            sleep(1)
        }
        XCTAssertTrue(far.firstMatch.exists)
        XCTAssertFalse(app.staticTexts["status"].exists)
    }

    /// GPS can take minutes, so a hike starts without it. Once the app knows that this was too early, it says so.
    func testAHikeStartedTooFarAwayIsNotKept() throws {
        XCUIDevice.shared.location = nil
        let app = try appWithTrails()
        takeLocationAway(from: app)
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
        app.buttons["Close"].firstMatch.tap()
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
            place((Self.onTrail.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), Self.onTrail.longitude))
            sleep(1)
        }
        XCTAssertTrue(stop.exists)
        stop.tap()
        XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["tab-hikes"].firstMatch.waitForExistence(timeout: 20))
        go(to: "hikes", in: app)
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Norway Ridge'")).firstMatch.exists)
    }

    func testAClosedHikeCannotBeStarted() throws {
        let app = try appWithTrails()
        app.launch()
        open("Chippewa Hills Pathway", in: app)
        XCTAssertTrue(notice("Closed", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start hike"].exists)
        XCTAssertFalse(app.buttons["Directions to the parking"].exists)
        app.buttons["Find another trail"].tap()
        XCTAssertTrue(app.buttons["Under 2 hours"].waitForExistence(timeout: 5))
    }

    func testAsksBeforeStartingAPartlyClosedHike() throws {
        // Away from it: this trail passes places where other tests leave the hiker.
        place(Self.onTrail)
        let app = try appWithTrails()
        app.launch()
        open("High Country Pathway", in: app)
        XCTAssertTrue(notice("Partly closed: 0.3\u{00A0}mi", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Directions to the parking"].waitForExistence(timeout: 5))
        app.buttons["Start hike"].tap()
        // Too far away or partly closed: both ask first, and neither starts by itself.
        let notNow = app.buttons["Not now"]
        XCTAssertTrue(notNow.waitForExistence(timeout: 5))
        notNow.tap()
        XCTAssertTrue(notNow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Start hike"].exists)
    }

    func testChoosesTheColors() throws {
        let app = try appWithTrails()
        app.launch()
        XCTAssertTrue(app.buttons["tab-hikes"].firstMatch.waitForExistence(timeout: 10))
        go(to: "hikes", in: app)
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
        XCTAssertTrue(app.buttons["tab-hikes"].firstMatch.waitForExistence(timeout: 10))
        go(to: "hikes", in: app)
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Dark"].waitForExistence(timeout: 5))
        XCTAssertLessThan(brightness(), 0.5)
        app.buttons["Automatic"].tap()
        XCTAssertTrue(app.buttons["Automatic"].isSelected)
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
}
