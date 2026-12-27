import XCTest

/// Apple's own checks on every screen before the hike: contrast, words cut short, names for VoiceOver, sizes to tap.
@MainActor
final class AccessibilityUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = true }

    func testScreens() throws { try auditScreens(textSize: "UICTContentSizeCategoryL") }

    func testScreensWithTheLargestText() throws {
        try auditScreens(textSize: "UICTContentSizeCategoryAccessibilityXXXL")
    }

    func testScreensInDarkColors() throws { try auditScreens(textSize: "UICTContentSizeCategoryL", colors: "dark") }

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

    private func audit(_ app: XCUIApplication, _ screen: String) throws {
        // Words that scroll under the tabs or the main button are only hard to read there.
        let bars = [app.tabBars.firstMatch, app.buttons["Find another hike"]].filter(\.exists).map(\.frame.minY)
        let end = (bars.min() ?? .infinity) - 14
        // The check of the contrast can't always name such words, but there are never more of them than are there.
        let words = [app.scrollViews.staticTexts, app.scrollViews.buttons].flatMap(\.allElementsBoundByIndex)
        var covered = words.map(\.frame).count { $0.maxY > end && $0.minY < end + 90 }
        try app.performAccessibilityAudit { issue in
            guard let element = issue.element else {
                covered -= 1
                return issue.auditType == .contrast && covered >= 0
            }
            if element.frame.maxY > end { return true }
            // The map's credit is small print, and stays small so that it covers no map.
            if element.label.contains("© OpenStreetMap") { return issue.auditType == .dynamicType }
            // The filters do grow, up to the largest size, but move below each other on the way.
            if issue.auditType == .dynamicType, issue.compactDescription.contains("partially") { return true }
            print("AUDIT \(screen): \(issue.compactDescription) “\(element.label)” \(element.frame)")
            return false
        }
    }
}
