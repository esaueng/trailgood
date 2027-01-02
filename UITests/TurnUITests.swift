import XCTest

/// Where to turn on a walk to follow: on the screen, and as a notification without it.
@MainActor
final class TurnUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    /// Far off, near, here, and gone after it was taken.
    func testSaysWhereToTurn() throws { try walkPastATurn(name: "light") }
    func testSaysWhereToTurnInDarkColors() throws { try walkPastATurn(["-colors", "dark"], name: "dark") }
    func testSaysWhereToTurnWithLargeText() throws {
        try walkPastATurn(
            ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], name: "large")
    }

    private func walkPastATurn(_ arguments: [String] = [], name: String) throws {
        let app = try startWalking(arguments)
        let (status, line) = (app.staticTexts["status"], app.staticTexts["status-line"])
        // It can be walked from either end, so first the hiker has to go some way.
        walk(Array(Self.turningOff[...6]))
        XCTAssertTrue(status.label.hasPrefix("Left in "), status.label)
        XCTAssertFalse(app.staticTexts["Turn left"].exists)
        keepPicture(of: app, "Turn far, \(name)")
        walk(Array(Self.turningOff[6...13]))
        XCTAssertTrue(status.label.hasPrefix("Left in ") && status.label.hasSuffix("ft"), status.label)
        keepPicture(of: app, "Turn near, \(name)")
        walk(Array(Self.turningOff[13...Self.turnHere]))
        XCTAssertEqual(status.label, "Turn left")
        keepPicture(of: app, "Turn here, \(name)")
        walk(Array(Self.turningOff[Self.turnHere...]))
        XCTAssertEqual(status.label, "On the trail")
        XCTAssertTrue(line.label.hasSuffix("along it."), line.label)
        end(app)
    }

    /// Who stands near the turn and faces back can't use a hand. Walking on, they can.
    func testFacingElsewhereItIsForTheMap() throws {
        let app = try startWalking(["-compass", "25"])
        let status = app.staticTexts["status"]
        walk(Array(Self.turningOff[...13]))
        XCTAssertTrue(status.label.hasPrefix("Left in "), status.label)
        stand(at: Self.turningOff[13], until: "Look at the map", in: app)
        keepPicture(of: app, "Turn, facing back")
        walk(Array(Self.turningOff[13...14]))
        XCTAssertTrue(status.label.hasPrefix("Left in ") || status.label == "Turn left", status.label)
        end(app)
    }

    /// With another app in front it comes as a notification, once, and it goes away by itself.
    func testATurnIsANotificationWithoutTheScreen() throws {
        let app = try startWalking()
        walk(Array(Self.turningOff[...7]))
        XCUIDevice.shared.press(.home)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = system.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'Left in '")
        ).firstMatch
        for (from, to) in zip(7..<Self.turnHere, 8...Self.turnHere) where !banner.exists {
            walk([Self.turningOff[from], Self.turningOff[to]], speed: 2)
        }
        XCTAssertTrue(banner.exists)
        XCTAssertFalse(banner.label.contains("Off your route"), banner.label)
        app.activate()
        end(app)
    }

    /// Turned off, nothing is told. The screen says it all the same.
    func testTurnedOffItIsOnlyOnTheScreen() throws {
        let app = try startWalking(turns: false)
        walk(Array(Self.turningOff[...7]))
        XCTAssertTrue(app.staticTexts["status"].label.hasPrefix("Left in "), app.staticTexts["status"].label)
        XCUIDevice.shared.press(.home)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = system.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Left in '"))
            .firstMatch
        for (from, to) in zip(7..<Self.turnHere, 8...Self.turnHere) {
            walk([Self.turningOff[from], Self.turningOff[to]], speed: 2)
            XCTAssertFalse(banner.exists)
        }
        app.activate()
        end(app)
    }

    // MARK: Helpers

    private func startWalking(_ arguments: [String] = [], turns: Bool = true) throws -> XCUIApplication {
        let start = Self.turningOff[0]
        place(start)
        let app = try appWithTrails()
        app.launchArguments += arguments
        allowWhatIsAsked()
        launchToHike(app, warnings: "{\"dark\":false,\"rain\":false,\"battery\":false,\"turns\":\(turns)}")
        endAnyHike(in: app)
        open("Wildcat East Trail", in: app)
        startHike(in: app, at: start, withoutItsMap: true)
        stand(at: start, until: "On the trail", in: app)
        return app
    }

    private func end(_ app: XCUIApplication) {
        let finish = app.buttons["End hike"]
        // Its first moments in front again.
        for _ in 0..<3 where !finish.waitForExistence(timeout: 3) { app.buttons["Pause"].tap() }
        finish.tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
    }
}
