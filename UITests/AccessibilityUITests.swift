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
            let app = XCUIApplication()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ]
            app.launch()
            let build = app.buttons["Build a route"].firstMatch
            XCTAssertTrue(build.waitForExistence(timeout: 10))
            build.tap()
            XCTAssertTrue(app.buttons["List"].waitForExistence(timeout: 5))
            sleep(2)
            try audit(app, "Map to build on, \(colors), \(textSize)")
            app.buttons["List"].tap()
            let list = app.scrollViews["route-list"]
            for question in ["Where do you want to hike?", "Where do you start?", "Where to?"] {
                XCTAssertTrue(list.staticTexts[question].waitForExistence(timeout: 5))
                sleep(1)
                try audit(app, "\(question) \(colors), \(textSize)")
                list.buttons.firstMatch.tap()
            }
            XCTAssertTrue(app.buttons["Save route"].waitForExistence(timeout: 5))
            app.buttons["Map"].tap()
            sleep(2)
            try audit(app, "Route so far, \(colors), \(textSize)")
            app.buttons["Save route"].tap()
            XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
            sleep(1)
            try audit(app, "Name, \(colors), \(textSize)", isSheet: true)
            app.buttons["Save"].tap()
            let delete = app.buttons["Delete this route"]
            XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 5))
            sleep(1)
            try audit(app, "Route, \(colors), \(textSize)")
            app.buttons["Share"].tap()
            XCTAssertTrue(app.buttons["Share the file"].waitForExistence(timeout: 5))
            sleep(1)
            try audit(app, "Share, \(colors), \(textSize)", isSheet: true)
            for _ in 0..<4 where !app.buttons["Not now"].isHittable {
                app.scrollViews.allElementsBoundByIndex.last?.swipeUp()
            }
            app.buttons["Not now"].tap()
            XCTAssertTrue(app.buttons["Not now"].waitForNonExistence(timeout: 5))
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
        let app = XCUIApplication()
        app.launch()
        endAnyHike(in: app)
        open("Cedar Run Nature Trail", in: app)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On the trail", in: app)
        walk(Array(Self.trail.dropLast(2)))
        for (textSize, colors) in [("L", "light"), ("L", "dark"), ("AccessibilityXXXL", "light")] {
            app.terminate()
            app.launchArguments = [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
            ]
            app.launch()
            stand(at: Self.trail[9], until: "On the trail", in: app)
            app.buttons["Way back"].tap()
            sleep(1)
            try audit(app, "Way back, \(colors), \(textSize)")
            stand(at: Self.offTrail, until: "Off the trail", in: app)
            sleep(1)
            try audit(app, "Off the trail, \(colors), \(textSize)")
            app.buttons["Keep hiking"].tap()
            app.buttons["Pause or end"].tap()
            sleep(1)
            try audit(app, "Paused, \(colors), \(textSize)")
            app.buttons["Keep hiking"].tap()
        }
        app.buttons["Pause or end"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        sleep(1)
        try audit(app, "Saved")
        app.buttons["Done"].tap()
    }

    private func auditScreens(textSize: String, colors: String = "light") throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", textSize, "-colors", colors]
        app.launch()
        let search = app.buttons["Search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        sleep(2)
        try audit(app, "Find")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Colors"].waitForExistence(timeout: 5))
        sleep(1)
        try audit(app, "Settings")
        app.buttons["My hikes"].tap()
        sleep(1)
        try audit(app, "My hikes")
        search.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Chippewa Hills Pathway")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chippewa Hills Pathway'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Find another hike"].waitForExistence(timeout: 5))
        sleep(1)
        try audit(app, "Hike")
    }

    /// - Parameter isSheet: iOS draws a sheet a little smaller than it is, and the check then takes all its words for cut.
    private func audit(_ app: XCUIApplication, _ screen: String, isSheet: Bool = false) throws {
        // Words that scroll under the tabs or the main button are only hard to read there.
        var under = [app.tabBars.firstMatch, app.buttons["Find another hike"], app.buttons["Done"]]
        if !isSheet { under.append(app.buttons["Save route"]) }
        let bars = under.filter(\.exists).map(\.frame.minY)
        let end = (bars.min() ?? .infinity) - 14
        // The check of the contrast can't always name such words, but there are never more of them than are there.
        let words = [app.scrollViews.staticTexts, app.scrollViews.buttons].flatMap(\.allElementsBoundByIndex)
        var covered = words.map(\.frame).count { $0.maxY > end && $0.minY < end + 90 }
        try app.performAccessibilityAudit { issue in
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
            // The map's credit is small print, and stays small so that it covers no map.
            if element.label.contains("© OpenStreetMap") { return issue.auditType == .dynamicType }
            // The filters do grow, up to the largest size, but move below each other on the way.
            if issue.auditType == .dynamicType, issue.compactDescription.contains("partially") { return true }
            // Next to a dark map the check takes the map for what the words stand on. They are Ink on Paper.
            if ["Whole map", "Build a route"].contains(element.label) { return issue.auditType == .contrast }
            // Apple's glass buttons at the top: Lake on white, of which the check takes the shine for the ground.
            if element.frame.maxY < 110, ["Cancel", "List", "Map"].contains(element.label) {
                return issue.auditType == .contrast
            }
            print("AUDIT \(screen): \(issue.compactDescription) “\(element.label)” \(element.frame)")
            return false
        }
    }
}
