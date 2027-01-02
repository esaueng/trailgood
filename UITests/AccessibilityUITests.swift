import XCTest

/// Apple's own checks on every screen: contrast, words cut short, names for VoiceOver, sizes to tap.
@MainActor
final class AccessibilityUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = true }

    func testScreens() throws { try auditScreens(textSize: "UICTContentSizeCategoryL") }

    func testScreensWithTheLargestText() throws {
        try auditScreens(textSize: "UICTContentSizeCategoryAccessibilityXXXL")
    }

    func testScreensInDarkColors() throws { try auditScreens(textSize: "UICTContentSizeCategoryL", colors: "dark") }

    func testScreensOfARoute() throws {
        for (textSize, colors) in [("L", "light"), ("L", "dark"), ("AccessibilityXXXL", "light")] {
            let app = try appWithTrails()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ]
            app.launch()
            XCTAssertTrue(app.buttons["tab-plan"].firstMatch.waitForExistence(timeout: 20))
            go(to: "plan", in: app)
            try audit(app, "Plan, \(colors), \(textSize)")
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Draw a route'")).firstMatch.tap()
            XCTAssertTrue(app.buttons["List"].waitForExistence(timeout: 5))
            sleep(2)
            try audit(app, "Map to draw on, \(colors), \(textSize)")
            app.buttons["List"].tap()
            let list = app.descendants(matching: .any)["route-list"].firstMatch
            for question in ["Where do you want to hike?", "Where do you start?", "Where to?"] {
                let asked = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", question)).firstMatch
                XCTAssertTrue(asked.waitForTheTrails())
                sleep(1)
                try audit(app, "\(question) \(colors), \(textSize)")
                list.buttons.firstMatch.tap()
            }
            let save = app.buttons["Save route"]
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            // Down to the map, where the sheet at its tallest leaves no button.
            sheet(in: app).tap()
            if sheet(in: app).value as? String != "Low" { sheet(in: app).tap() }
            sleep(2)
            keepPicture(of: app, "Route so far, \(colors), \(textSize)")
            try audit(app, "Route so far, \(colors), \(textSize)")
            app.buttons["Close"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Keep drawing"].waitForExistence(timeout: 5))
            sleep(1)
            try audit(app, "Leave, \(colors), \(textSize)", isSheet: true)
            app.buttons["Keep drawing"].tap()
            XCTAssertTrue(app.buttons["Keep drawing"].waitForNonExistence(timeout: 5))
            save.tap()
            let rename = app.buttons["Rename"]
            let delete = app.buttons["Delete this route"]
            XCTAssertTrue(rename.waitForExistence(timeout: 10))
            sleep(1)
            keepPicture(of: app, "Route, \(colors), \(textSize)")
            try audit(app, "Route, \(colors), \(textSize)")
            scroll(to: rename, in: app)
            rename.tap()
            XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
            sleep(1)
            try audit(app, "Name, \(colors), \(textSize)", isSheet: true)
            app.buttons["Save"].tap()
            XCTAssertTrue(app.buttons["Save"].waitForNonExistence(timeout: 5))
            scroll(to: delete, in: app)
            try audit(app, "End of a route, \(colors), \(textSize)")
            // The audit tries larger text, which leaves the page elsewhere.
            scroll(to: delete, in: app)
            delete.tap()
            sleep(1)
            try audit(app, "Delete, \(colors), \(textSize)", isSheet: true)
            app.buttons["Delete"].tap()
            XCTAssertTrue(app.staticTexts["Your routes"].waitForExistence(timeout: 5))
        }
    }

    func testScreensOnTheTrail() throws {
        place(Self.onTrail)
        // With old closures, as that is one line more.
        let app = try appWithTrails(daysOld: 10)
        let old = app.staticTexts["old-closures"]
        app.launch()
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app, withOldClosures: true)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        XCTAssertTrue(old.label.hasPrefix("Closures are old, last read on "), old.label)
        walk(Array(Self.trail.dropLast(2)))
        for (textSize, colors) in [("L", "light"), ("L", "dark"), ("AccessibilityXXXL", "light")] {
            app.terminate()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ]
            app.launch()
            stand(at: Self.trail[9], until: "On the trail", in: app)
            // The hike goes on after a restart, and says it still.
            XCTAssertTrue(old.exists)
            app.buttons["Way back"].tap()
            sleep(1)
            // With the largest text there is room for one button on the map, and that is this one.
            XCTAssertTrue(app.buttons["Go to where you are"].firstMatch.isHittable)
            keepPicture(of: app, "On the trail with old closures, \(colors), \(textSize)")
            try audit(app, "Way back, \(colors), \(textSize)")
            stand(at: Self.offTrail, until: "Off the trail", in: app)
            sleep(1)
            // It takes no warning's place.
            XCTAssertTrue(old.exists && app.staticTexts["status-line"].exists)
            keepPicture(of: app, "Off the trail with old closures, \(colors), \(textSize)")
            try audit(app, "Off the trail, \(colors), \(textSize)")
            app.buttons["Keep hiking"].tap()
            app.buttons["Pause"].tap()
            sleep(1)
            try audit(app, "Paused, \(colors), \(textSize)")
            app.buttons["Keep hiking"].tap()
        }
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        sleep(1)
        try audit(app, "Saved")
        app.buttons["Done"].tap()
        // From its page, with the largest text too.
        for (textSize, colors) in [("L", "dark"), ("XXXL", "light"), ("AccessibilityXXXL", "light")] {
            app.terminate()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ]
            app.launch()
            go(to: "hikes", in: app)
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cedar Run Nature Trail'")).firstMatch
            // The bar floats over the list, and would take the tap.
            let bar = app.buttons["tab-hikes"].firstMatch.frame.minY - 20
            for _ in 0..<8 where !row.exists || row.frame.midY > bar {
                app.scrollViews.firstMatch.swipeUp(velocity: .slow)
            }
            row.tap()
            let share = app.buttons["Share"]
            XCTAssertTrue(share.waitForExistence(timeout: 5))
            sleep(1)
            keepPicture(of: app, "Saved hike, \(colors), \(textSize)")
            raiseTheSheet(in: app)
            keepPicture(of: app, "All of a saved hike, \(colors), \(textSize)")
            try audit(app, "Saved hike, \(colors), \(textSize)")
            share.tap()
            XCTAssertTrue(app.buttons["Share the file"].waitForExistence(timeout: 5))
            sleep(1)
            keepPicture(of: app, "Share a hike, \(colors), \(textSize)")
            try audit(app, "Share a hike, \(colors), \(textSize)", isSheet: true)
        }
    }

    /// While the app looks for the hiker, on Find and at the start of a hike. Runs before the others, as they leave a
    /// place behind.
    func testFindingYou() throws {
        XCUIDevice.shared.location = nil
        let app = try appWithTrails()
        takeLocationAway(from: app)
        let finding = app.buttons["Finding you"]
        for (textSize, colors) in [("L", "light"), ("L", "dark"), ("AccessibilityXXXL", "light")] {
            app.terminate()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ]
            app.launch()
            XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
            let show = app.buttons["Go to where you are"]
            if (textSize, colors) == ("L", "light") {
                XCTAssertTrue(show.waitForExistence(timeout: 5))
                show.tap()
                let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
                XCTAssertTrue(prompt.waitForExistence(timeout: 10))
                prompt.tap()
            }
            guard finding.waitForExistence(timeout: 5) else {
                throw XCTSkip("The simulator still knows a location from before. This needs one that never had any.")
            }
            XCTAssertFalse(finding.isEnabled)
            sleep(1)
            keepPicture(of: app, "Find while finding you, \(colors), \(textSize)")
            try audit(app, "Find while finding you, \(colors), \(textSize)")

            // Only for some seconds, and going back stops it.
            open("Norway Ridge Pathway", in: app)
            XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
            app.buttons["Start hike"].tap()
            XCTAssertTrue(finding.waitForExistence(timeout: 2))
            keepPicture(of: app, "Start while finding you, \(colors), \(textSize)")
            try app.performAccessibilityAudit(for: .contrast) { $0.element?.label != "Finding you" }
            closePages(in: app)
        }
    }

    /// Everything about the maps of the regions and the age of the closures.
    func testScreensOfTheMaps() throws { try auditMaps("L", "light") }

    func testScreensOfTheMapsInDarkColors() throws { try auditMaps("L", "dark") }

    func testScreensOfTheMapsWithTheLargestText() throws { try auditMaps("AccessibilityXXXL", "light") }

    private func auditMaps(_ textSize: String, _ colors: String) throws {
        var edition = try TestEdition(daysOld: 10)
        addTeardownBlock { @MainActor [edition] in edition.remove() }
        edition.pause = 60_000
        try edition.set("cellular", true)
        // At this trail, so that nothing says that it is too far away.
        place((45.163724, -84.462977))
        let app = edition.app([
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
        ])
        app.launch()
        func check(_ screen: String, isSheet: Bool = false) throws {
            sleep(1)
            keepPicture(of: app, "\(screen), \(colors), \(textSize)")
            try audit(app, "\(screen), \(colors), \(textSize)", isSheet: isSheet)
        }
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        showTheList(in: app)
        XCTAssertTrue(app.staticTexts["Closures are old"].waitForExistence(timeout: 20))
        try check("Find with old closures")

        open("Shingle Mill Pathway", in: app)
        XCTAssertTrue(app.staticTexts["The map isn’t on this iPhone yet."].waitForExistence(timeout: 5))
        try check("Trail without its map")
        app.buttons["Start hike"].tap()
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 10))
        try check("Old closures before the start", isSheet: true)
        pressInSheet("Start hike", in: app)
        let without = app.buttons["Start without it"]
        XCTAssertTrue(without.waitForExistence(timeout: 5))
        try check("No map before the start", isSheet: true)
        pressInSheet("Get the map", in: app)
        XCTAssertTrue(app.buttons["Use cellular now"].waitForExistence(timeout: 10))
        try check("Map waits for Wi-Fi")

        // The map of the region that is missing, over the bar.
        go(to: "find", in: app)
        lowerTheSheet(in: app)
        lookCloser(at: (45.163724, -84.462977), in: app)
        try check("Find with the offer of a map")

        openSettings("Maps on this iPhone", in: app)
        XCTAssertTrue(app.staticTexts["map-space"].waitForExistence(timeout: 5))
        try check("Maps")
        raiseTheSheet(in: app)
        try check("Maps, the list")
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete, '")).firstMatch
        // In small steps, as the page forgets what is above it.
        for _ in 0..<15 where !delete.exists || delete.frame.maxY > app.frame.maxY - 40 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        try check("Maps, further down")
        delete.tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForExistence(timeout: 5))
        try check("Delete a map", isSheet: true)
        app.terminate()
    }

    func testKindsOfMap() throws { try auditKinds("L", "light") }

    func testKindsOfMapInDarkColors() throws { try auditKinds("L", "dark") }

    func testKindsOfMapWithTheLargestText() throws { try auditKinds("AccessibilityXXXL", "light") }

    private func auditKinds(_ textSize: String, _ colors: String) throws {
        var edition = try TestEdition()
        addTeardownBlock { @MainActor [edition] in edition.remove() }
        edition.mapsHaveLines = false
        let arguments = [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            "-keepsMapsNew", setting("false"), "-mapKind", setting(#""mountain""#),
        ]
        let app = edition.app(arguments)
        func check(_ screen: String) throws {
            sleep(2)
            keepPicture(of: app, "\(screen), \(colors), \(textSize)")
            try audit(app, "\(screen), \(colors), \(textSize)")
        }
        app.launch()
        open("Norway Ridge Pathway", in: app)
        sheet(in: app).swipeDown()
        try check("Mountain without height lines")
        let kinds = openTheKindsOfMap(in: app)
        let get = kinds.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Get the height lines, '")).firstMatch
        XCTAssertTrue(get.waitForExistence(timeout: 5))
        try check("Kinds of map without height lines")
        // With the largest text it is further down.
        for _ in 0..<4 where !get.isHittable { kinds.swipeUp() }
        get.tap()
        XCTAssertTrue(get.waitForNonExistence(timeout: 20))
        try check("Kinds of map")
        closeTheKindsOfMap(in: app)
        try check("Mountain")
        closePages(in: app)
        openSettings("Kind of map", in: app)
        try check("Kind of map in Settings")
    }

    func testScreensOfTheWeather() throws { try auditWeather("L", "light") }

    func testScreensOfTheWeatherInDarkColors() throws { try auditWeather("L", "dark") }

    func testScreensOfTheWeatherWithTheLargestText() throws { try auditWeather("AccessibilityXXXL", "light") }

    private func auditWeather(_ textSize: String, _ colors: String) throws {
        let edition = try TestEdition()
        addTeardownBlock { @MainActor in edition.remove() }
        try edition.set(.front)
        let app = edition.app([
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
        ])
        func check(_ screen: String) throws {
            sleep(1)
            keepPicture(of: app, "\(screen), \(colors), \(textSize)")
            try audit(app, "\(screen), \(colors), \(textSize)")
        }
        app.launch()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        showTheList(in: app)
        XCTAssertTrue(app.buttons["weather-line"].waitForExistence(timeout: 20))
        try check("Find with the weather")
        open("Norway Ridge Pathway", in: app)
        XCTAssertTrue(app.staticTexts["caution"].firstMatch.waitForExistence(timeout: 10))
        if sheet(in: app).value as? String != "Tall" { sheet(in: app).tap() }
        try check("Trail with an alert")
        let map = app.buttons["Rain map"].firstMatch
        scroll(to: app.staticTexts["trail-weather-line"], in: app)
        try check("Weather of a trail")
        scroll(to: map, in: app)
        try check("Weather of a trail, further down")
        map.tap()
        let time = app.sliders["rain-time"]
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        time.adjust(toNormalizedSliderPosition: 0.75)
        try check("Rain map")
        sheet(in: app).tap()
        try check("Rain map, pulled up")
    }

    /// Hikes with one in it, and what can be done with all of them.
    func testScreensWithAHike() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        walk(Array(Self.trail))
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        for (textSize, colors) in [("L", "light"), ("L", "dark"), ("AccessibilityXXXL", "light")] {
            app.terminate()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ]
            app.launch()
            XCTAssertTrue(app.buttons["tab-hikes"].firstMatch.waitForExistence(timeout: 20))
            go(to: "hikes", in: app)
            // Until the small map is drawn.
            sleep(3)
            keepPicture(of: app, "Hikes with one, \(colors), \(textSize)")
            try audit(app, "Hikes with one, \(colors), \(textSize)")
            openSettings("Your data", in: app)
            let delete = app.buttons["Delete all hikes"]
            scroll(to: delete, in: app)
            delete.tap()
            XCTAssertTrue(app.staticTexts["Delete all hikes?"].waitForExistence(timeout: 5))
            sleep(1)
            keepPicture(of: app, "Delete all hikes, \(colors), \(textSize)")
            try audit(app, "Delete all hikes, \(colors), \(textSize)", isSheet: true)
        }
        app.terminate()
    }

    /// A hike without a trail, from the question before it to the way back.
    func testScreensWithoutATrail() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        launchToHike(app)
        endAnyHike(in: app)
        go(to: "hikes", in: app)
        startAnywhere(in: app, at: Self.onTrail)
        stand(at: Self.onTrail, until: "Hiking", in: app)
        walk(Array(Self.trail.dropLast(2)))
        for (textSize, colors) in [("L", "light"), ("L", "dark"), ("AccessibilityXXXL", "light")] {
            app.terminate()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ]
            app.launch()
            stand(at: Self.trail[9], until: "Hiking", in: app)
            XCTAssertTrue(app.buttons["Way back"].waitForExistence(timeout: 10))
            sleep(1)
            keepPicture(of: app, "Hiking without a trail, \(colors), \(textSize)")
            try audit(app, "Hiking without a trail, \(colors), \(textSize)")
            app.buttons["Way back"].tap()
            sleep(1)
            keepPicture(of: app, "Way back without a trail, \(colors), \(textSize)")
            try audit(app, "Way back without a trail, \(colors), \(textSize)")
            app.buttons["Keep hiking"].tap()
        }
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.terminate()
    }

    /// The hiker's own photos: one and many, and a few of which one has no place.
    func testScreensOfPhotos() throws { try auditPhotos([1, 30], "L", "light") }
    func testScreensOfAFewPhotos() throws { try auditPhotos([5], "L", "light") }

    func testScreensOfPhotosInDarkColors() throws { try auditPhotos([1, 30], "L", "dark") }
    func testScreensOfAFewPhotosInDarkColors() throws { try auditPhotos([5], "L", "dark") }

    func testScreensOfPhotosWithTheLargestText() throws { try auditPhotos([1, 30], "AccessibilityXXXL", "light") }
    func testScreensOfAFewPhotosWithTheLargestText() throws { try auditPhotos([5], "AccessibilityXXXL", "light") }

    private func auditPhotos(_ counts: [Int], _ textSize: String, _ colors: String) throws {
        for count in counts {
            let edition = try editionWithAHike()
            let app = edition.app([
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ])
            var photos = (0..<count).map { (at: Optional((Double($0) + 0.6) / (Double(count) + 0.4)), name: "") }
            if count == 5 {
                photos[4].at = nil
                photos.append((at: 0.5, name: "cloud"))
            }
            try use(photos: photos, isPlain: false, in: app)
            func check(_ screen: String, isSheet: Bool = false) throws {
                sleep(2)
                let name = "\(screen), \(count == 1 ? "1 photo" : "\(count) photos"), \(colors), \(textSize)"
                keepPicture(of: app, name)
                try audit(app, name, isSheet: isSheet)
            }
            app.launch()
            openTheHike(in: app)
            raiseTheSheet(in: app)
            if count == 1 {
                reveal(add(in: app), in: app)
                try check("Add photos")
            }
            addPhotos(in: app)
            let first = small(1, of: count, in: app)
            XCTAssertTrue(first.waitForExistence(timeout: 60))
            reveal(first, in: app)
            try check("Photos of a hike")
            // The check with other text sizes moves the page.
            reveal(first, in: app)
            // And it leaves a button that is there and works as one that can't be hit, so a finger has to do it.
            first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            XCTAssertTrue(app.images["large-photo"].waitForExistence(timeout: 5))
            try check("Large photo")
            if count == 5 {
                for _ in 0..<4 { app.swipeLeft() }
                try check("Large photo without a place")
                app.buttons["Remove this photo"].tap()
                try check("Before removing a photo", isSheet: true)
                app.buttons["Keep it"].tap()
            }
            app.buttons["Close"].firstMatch.tap()
            XCTAssertTrue(app.images["large-photo"].waitForNonExistence(timeout: 5))
            for _ in 0..<5 where sheet(in: app).value as? String != "Low" {
                sheet(in: app).swipeDown()
                sleep(1)
            }
            try check("Photos on the map")
            app.terminate()
        }
    }

    /// What of a hike goes to TrailGood, before and after it was sent.
    func testScreensOfSendingAHike() throws { try auditSending("L", "light") }

    func testScreensOfSendingAHikeInDarkColors() throws { try auditSending("L", "dark") }

    func testScreensOfSendingAHikeWithTheLargestText() throws { try auditSending("AccessibilityXXXL", "light") }

    private func auditSending(_ textSize: String, _ colors: String) throws {
        let edition = try editionWithAHike()
        try edition.setSending("offline", true)
        let app = edition.app([
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
        ])
        app.launch()
        openTheHike(in: app)
        func check(_ screen: String) throws {
            sleep(2)
            keepPicture(of: app, "\(screen), \(colors), \(textSize)")
            try audit(app, "\(screen), \(colors), \(textSize)")
        }
        openSending(in: app)
        try check("Help the map")
        raiseTheSheet(in: app)
        for _ in 0..<(textSize == "L" ? 1 : 6) { app.scrollViews.firstMatch.swipeUp(velocity: .fast) }
        try check("Help the map, its end")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.buttons["Try now"].waitForExistence(timeout: 10))
        for _ in 0..<6 where !app.staticTexts["Help the map"].isHittable { app.scrollViews.firstMatch.swipeDown() }
        try check("Waiting to be sent")
        try edition.setSending("offline", false)
        app.buttons["Try now"].tap()
        XCTAssertTrue(app.buttons["Take it back"].waitForExistence(timeout: 10))
        try check("Sent")
    }

    /// The heart rate of a finished hike: offered, shown, and what is said when there is none.
    func testScreensOfTheHeartRate() throws { try auditHeart("L", "light") }

    func testScreensOfTheHeartRateInDarkColors() throws { try auditHeart("L", "dark") }

    func testScreensOfTheHeartRateWithTheLargestText() throws { try auditHeart("AccessibilityXXXL", "light") }

    private func auditHeart(_ textSize: String, _ colors: String) throws {
        let edition = try editionWithAHike()
        // Not chosen yet, and then turned on.
        for (kind, wish) in [("all", ""), ("all", "true"), ("gap", "true"), ("few", "true"), ("none", "true")] {
            let app = edition.app([
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
                "-hasWatch", "YES", "-heartRates", kind, "-showsHeartRate", setting(wish),
            ])
            app.launch()
            openTheHike(in: app)
            raiseTheSheet(in: app)
            let offer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Show heart rate'")).firstMatch
            let block = app.staticTexts["Heart rate"].firstMatch
            let shown = wish.isEmpty ? offer : block
            XCTAssertTrue(shown.waitForExistence(timeout: 10), app.debugDescription)
            let screen = wish.isEmpty ? "Heart rate offered" : "Heart rate, \(kind)"
            // Its heading at the top, and the rest of the block below.
            bringUp(shown, in: app)
            XCTAssertTrue(shown.isHittable, "\(screen) isn't on the screen: \(shown.frame)")
            keepPicture(of: app, "\(screen), \(colors), \(textSize)")
            try audit(app, "\(screen), \(colors), \(textSize)")
            if textSize != "L", !wish.isEmpty {
                for (pulls, part) in [(1, "its middle"), (2, "its end")] {
                    // The audit leaves the page somewhere else.
                    bringUp(shown, in: app)
                    XCTAssertTrue(shown.isHittable, "\(screen) isn't on the screen: \(shown.frame)")
                    for _ in 0..<pulls { pull(app, by: 0.45) }
                    keepPicture(of: app, "\(screen), \(part), \(colors), \(textSize)")
                    try audit(app, "\(screen), \(part), \(colors), \(textSize)")
                }
            }
            app.terminate()
        }
    }

    /// The heart rate that a watch sends during a hike.
    func testScreensOfTheHeartRateDuringAHike() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        endAnyHike(in: app)
        for (textSize, colors) in [("L", "light"), ("L", "dark"), ("AccessibilityXXXL", "light")] {
            app.terminate()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
                "-otherDevice", "begins", "-otherTrail", "cedar-run-nature-trail", "-otherHeart", "128",
            ]
            launchToHike(app)
            XCTAssertTrue(app.staticTexts["status"].waitForTheTrails())
            if app.buttons["Allow"].firstMatch.waitForExistence(timeout: 4) {
                app.buttons["Allow"].firstMatch.tap()
                allowWhatIsAsked()
            }
            raiseTheSheet(in: app)
            let heart = app.staticTexts["heart-now"].firstMatch
            XCTAssertTrue(heart.waitForExistence(timeout: 30), app.debugDescription)
            for _ in 0..<20 where !heart.isHittable || heart.frame.minY > app.frame.height * 0.6 {
                app.scrollViews.firstMatch.swipeUp(velocity: .slow)
            }
            sleep(1)
            keepPicture(of: app, "Heart rate during a hike, \(colors), \(textSize)")
            try audit(app, "Heart rate during a hike, \(colors), \(textSize)")
            endAnyHike(in: app)
        }
    }

    /// Every page under Settings, from its top to its end.
    func testScreensOfSettings() throws { try auditSettings("L", "light") }

    func testScreensOfSettingsInDarkColors() throws { try auditSettings("L", "dark") }

    func testScreensOfSettingsWithTheLargestText() throws { try auditSettings("AccessibilityXXXL", "light") }

    private func auditSettings(_ textSize: String, _ colors: String) throws {
        let app = try appWithTrails()
        app.launchArguments = [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
        ]
        app.launch()
        XCTAssertTrue(app.buttons["tab-hikes"].firstMatch.waitForExistence(timeout: 20))
        go(to: "hikes", in: app)
        keepPicture(of: app, "Hikes, \(colors), \(textSize)")
        openSettings(in: app)
        func check(_ page: String) throws {
            keepPicture(of: app, "\(page), \(colors), \(textSize)")
            try audit(app, "\(page), \(colors), \(textSize)")
            // The end of it too.
            for _ in 0..<3 { app.swipeUp(velocity: .fast) }
            sleep(1)
            keepPicture(of: app, "\(page), its end, \(colors), \(textSize)")
            try audit(app, "\(page), its end, \(colors), \(textSize)")
        }
        let pages = [
            "Your pace", "Units", "Warnings and safety", "Apple Health", "Apple Watch", "Your data", "Help",
            "About and sources",
        ]
        try check("Settings")
        for page in pages {
            press(page, in: app)
            try check(page)
            if page == "About and sources" {
                press("Licenses and thanks", in: app)
                try check("Licenses and thanks")
                app.buttons["Close"].firstMatch.tap()
                sleep(1)
            }
            // The page keeps where it was, and its button is at its top.
            for _ in 0..<12 where !app.buttons["Back to Settings"].firstMatch.isHittable {
                app.swipeDown(velocity: .fast)
            }
            app.buttons["Back to Settings"].firstMatch.tap()
            sleep(1)
        }
    }

    /// With the largest text the buttons of a sheet are below its words. The page behind it can have the same button.
    private func pressInSheet(_ name: String, in app: XCUIApplication) {
        let buttons = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name))
        let last = { buttons.allElementsBoundByIndex.last { $0.isHittable && $0.frame.maxY < app.frame.maxY } }
        for _ in 0..<6 where last() == nil { app.scrollViews.allElementsBoundByIndex.last?.swipeUp() }
        guard let button = last() else { return XCTFail("No “\(name)” to tap") }
        button.tap()
    }

    private func auditScreens(textSize: String, colors: String = "light") throws {
        let app = try appWithTrails()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", textSize, "-colors", colors]
        app.launch()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        try audit(app, "Map")
        showTheList(in: app)
        try audit(app, "Find")
        go(to: "hikes", in: app)
        try audit(app, "Hikes")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Colors"].waitForExistence(timeout: 5))
        sleep(1)
        try audit(app, "Settings")
        open("Norway Ridge Pathway", in: app)
        XCTAssertTrue(app.buttons["Start hike"].waitForExistence(timeout: 5))
        sleep(1)
        try audit(app, "Trail")
        open("Chippewa Hills Pathway", in: app)
        XCTAssertTrue(app.buttons["Find another trail"].waitForExistence(timeout: 5))
        sleep(1)
        try audit(app, "Closed trail")
    }

    /// - Parameter isSheet: iOS draws a sheet a little smaller than it is, and the check then takes all its words for cut.
    func audit(_ app: XCUIApplication, _ screen: String, isSheet: Bool = false) throws {
        // Words that scroll under the bar or the main button are only hard to read there.
        var under = [
            app.descendants(matching: .any)["bar"].firstMatch, app.buttons["Find another trail"], app.buttons["Done"],
            app.buttons["Try now"], app.buttons["Take it back"],
        ]
        if !isSheet {
            under += [
                "Save route", "Directions to the parking", "Directions to the start", "Start hike", "Delete this hike",
                "Publish",
            ].map { app.buttons[$0].firstMatch }
        }
        let bars = under.filter(\.exists).map(\.frame.minY)
        let end = (bars.min() ?? .infinity) - 14
        // The check of the contrast can't always name such words, but there are never more of them than are there.
        // One can be gone by the time it is asked for its place.
        let words = [app.scrollViews.staticTexts, app.scrollViews.buttons].flatMap(\.allElementsBoundByIndex)
        // A page on the sheet goes on below the screen, and what has scrolled out at the top is still there too.
        let handle = sheet(in: app)
        let isTall = handle.exists && handle.value as? String == "Tall"
        let top = handle.exists ? handle.frame.maxY - 1 : 0
        let outOfSight = words.compactMap { try? $0.snapshot().frame }.count {
            handle.exists && !isSheet
                ? $0.maxY > min(end, app.frame.maxY) || $0.minY < top : $0.maxY > end && $0.minY < end + 90
        }
        var covered = outOfSight
        let onMap = app.descendants(matching: .any)["scale"].firstMatch
        let scale = onMap.exists ? onMap.frame.insetBy(dx: -1, dy: -1) : .null
        let strip = app.descendants(matching: .any)["trailhead"].firstMatch
        let offer = app.descendants(matching: .any)["map-offer"].firstMatch
        let onStrip = strip.exists ? strip.frame : offer.exists ? offer.frame : .null
        func isFine(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
            if isSheet, issue.auditType == .textClipped { return true }
            guard let element = issue.element else {
                covered -= 1
                if [.contrast, .textClipped].contains(issue.auditType), covered >= 0 { return true }
                // The names on the map. VoiceOver reads what the screen says about the map instead.
                if issue.auditType == .elementDetection, app.staticTexts["status"].exists { return true }
                // The same on the map behind a sheet, and Apple's keyboard.
                if issue.auditType == .elementDetection, isSheet { return true }
                print("AUDIT \(screen): \(issue.compactDescription), \(issue.detailedDescription)")
                return false
            }
            if element.frame.maxY > end { return true }
            // Nor can words be measured at the lower edge of the screen, with only their tops in sight or behind buttons.
            if issue.auditType == .contrast, element.frame.minY > app.frame.maxY - 20 { return true }
            // What has scrolled out at the top of the sheet, halfway or all of it.
            if issue.auditType == .contrast, element.frame.minY < top, isTall || element.elementType == .staticText {
                return true
            }
            // The filters go on beyond the side of the screen. Of one at the edge there is too little to measure.
            if issue.auditType == .contrast, element.frame.maxX > app.frame.maxX, element.frame.minY < end {
                return true
            }
            // With larger words the average moves from beside this title to below it, and the check takes both for cut. The
            // picture with text of the size XXXL shows all of them.
            if issue.auditType == .textClipped, !screen.contains("AccessibilityXXXL"),
                element.label == "Pace, mile by mile" || element.label.hasSuffix(" a mile on average")
            {
                return true
            }
            // The map's credit is small print, and stays small so that it covers no map.
            if element.label.contains("© OpenStreetMap") { return issue.auditType == .dynamicType }
            // The filters do grow, up to the largest size, but move below each other on the way.
            if issue.auditType == .dynamicType, issue.compactDescription.contains("partially") { return true }
            // Next to a dark map the check takes the map for what the words stand on. They are Ink on Paper.
            if element.label == "Whole map" || scale.contains(element.frame) { return issue.auditType == .contrast }
            // The same for the row at a trailhead, or with the offer of a map. Measured on a picture in dark colors it is 13 to 1.
            if onStrip.contains(element.frame), issue.auditType == .contrast { return true }
            // The kinds of map have a picture over their name, and the check takes its colors for those of the word. That is
            // Ink or Lake on Paper.
            if ["Map", "Mountain"].contains(element.label), element.frame.height > 66, issue.auditType == .contrast {
                return true
            }
            // The same for the small photos in a row. Under them it is Ink on Paper.
            if screen.hasPrefix("Photos of a hike") || screen.hasPrefix("2 Pick"), issue.auditType == .contrast,
                element.label.hasSuffix("mi in") || element.label == "No place"
            {
                return true
            }
            // Further down the page they are out of sight, and the check with other text sizes moves the page to them. That
            // nothing of these words is cut is looked at on "2 Pick", with the same photos.
            if screen.hasPrefix("10 Waiting"), issue.auditType == .textClipped,
                element.label.hasSuffix("mi in") || element.label == "No place"
            {
                return true
            }
            // And for the month under those of other hikers.
            if screen.hasPrefix("Trail photos,"), issue.auditType == .contrast,
                element.label.wholeMatch(of: /[A-Z][a-z]{2} [0-9]{4}/) != nil
            {
                return true
            }
            // With the largest text the words under a large photo scroll, and those out of sight are behind it.
            if screen.hasPrefix("Trail photo, its end"), issue.auditType == .contrast {
                let words = app.scrollViews.containing(.button, identifier: "Report this photo").firstMatch
                if element.frame.minY < words.frame.minY { return true }
            }
            print("AUDIT \(screen): \(issue.compactDescription) “\(element.label)” \(element.frame)")
            return false
        }
        // The contrast first and by itself: the check with other text sizes moves the page, and the colors are then
        // looked for where the words no longer are.
        for types in [.contrast, .all.subtracting(.contrast)] as [XCUIAccessibilityAuditType] {
            covered = outOfSight
            try app.performAccessibilityAudit(for: types) { isFine($0) }
        }
    }
}
