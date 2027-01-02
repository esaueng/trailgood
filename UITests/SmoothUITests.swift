import UIKit
import XCTest

/// What a hiker sees as a jump or a flash: things that moved while they were elsewhere, and maps that come late.
@MainActor
final class SmoothUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testFindIsAsItWasAfterAHike() throws {
        let app = try launched()
        // The map stays where the hiker has moved it.
        drag(in: app, from: CGVector(dx: 0.4, dy: 0.25), to: CGVector(dx: 0.6, dy: 0.33))
        sleep(2)
        // At half the height the list begins just over the bar: of its first row the name can be seen.
        let same = app.buttons[rows(in: app).firstMatch.label].firstMatch
        let bar = app.buttons["tab-find"].firstMatch.frame.minY
        XCTAssertLessThan(same.frame.minY + 24, bar)
        sleep(1)
        let (frame, before) = (same.frame, app.screenshot().image)

        same.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 130, dy: 20)).tap()
        XCTAssertTrue(app.staticTexts["Good to know"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tab-find"].exists)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertEqual(same.frame.minY, frame.minY, accuracy: 0.5)
        // The map without the clock above it and the list below it.
        let high = app.frame.height * 0.16
        let map = CGRect(x: 0, y: high, width: app.frame.width * 0.9, height: high)
        let after = app.screenshot().image
        XCTAssertLessThan(try difference(before, after, in: map), 0.02)

        // And the list where they have scrolled it, with the sheet at its tallest.
        for _ in 0..<2 { drag(in: app, from: CGVector(dx: 0.6, dy: 0.8), to: CGVector(dx: 0.6, dy: 0.4)) }
        XCTAssertEqual(sheet(in: app).value as? String, "Tall")
        let other = try rowInTheMiddle(of: app)
        XCTAssertNotEqual(other.label, same.label)
        let place = other.frame.minY
        other.tap()
        XCTAssertTrue(app.staticTexts["Good to know"].waitForExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(sheet(in: app).value as? String, "Tall")
        XCTAssertEqual(other.frame.minY, place, accuracy: 0.5)
    }

    /// To Mountain and back, and the map has not moved. In between only the ground is another.
    func testAnotherKindOfMapKeepsThePlace() throws {
        let app = try launched()
        open("Norway Ridge Pathway", in: app)
        sheet(in: app).swipeDown()
        sleep(3)
        let part = CGRect(
            x: 0, y: app.frame.height * 0.2, width: app.frame.width * 0.75, height: app.frame.height * 0.4)
        let plain = app.screenshot().image
        for kind in ["Mountain", "Map"] {
            openTheKindsOfMap(in: app).buttons[kind].tap()
            closeTheKindsOfMap(in: app)
            sleep(2)
            let now = app.screenshot().image
            if kind == "Map" {
                XCTAssertLessThan(try difference(plain, now, in: part), 0.01)
            } else {
                // The colors of the ground are soft.
                XCTAssertGreaterThan(try difference(plain, now, in: part, by: 6), 0.2)
            }
        }
    }

    func testMapsOfTheListAreThereAtOnce() throws {
        let app = try launched()
        showTheList(in: app)
        let first = try rowInTheMiddle(of: app)
        waitForTheMap(of: first)
        for _ in 0..<2 { drag(in: app, from: CGVector(dx: 0.6, dy: 0.85), to: CGVector(dx: 0.6, dy: 0.5)) }
        XCTAssertFalse(first.exists && first.isHittable)
        // Back to it, and no further: the sheet would follow the finger.
        for _ in 0..<3 where !first.exists || !first.isHittable {
            drag(in: app, from: CGVector(dx: 0.6, dy: 0.5), to: CGVector(dx: 0.6, dy: 0.88))
        }
        XCTAssertTrue(hasMap(first))

        // Also when the app is opened again.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        showAllOfMichigan(in: app)
        showTheList(in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(hasMap(first))
    }

    private func launched() throws -> XCUIApplication {
        let app = try appWithTrails()
        app.launchArguments = ["-colors", "light"]
        app.launch()
        endAnyHike(in: app)
        showAllOfMichigan(in: app)
        XCTAssertTrue(rows(in: app).firstMatch.waitForExistence(timeout: 20))
        // The first look for the hiker can give the list another order.
        sleep(3)
        return app
    }

    /// The trails in the list: each says how long it is.
    private func rows(in app: XCUIApplication) -> XCUIElementQuery {
        app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS ', ' AND label CONTAINS 'mi'"))
    }

    /// One that nothing covers. Held by its words, as its place in the list can change.
    private func rowInTheMiddle(of app: XCUIApplication) throws -> XCUIElement {
        let high = app.frame.height
        let row = rows(in: app).allElementsBoundByIndex.first {
            $0.frame.midY > high * 0.55 && $0.frame.maxY < high * 0.88
        }
        return app.buttons[try XCTUnwrap(row).label].firstMatch
    }

    private func drag(in app: XCUIApplication, from: CGVector, to: CGVector) {
        app.coordinate(withNormalizedOffset: from).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: to), withVelocity: .default,
            thenHoldForDuration: 0.2)
    }

    /// The first time it has to be drawn, which the build for tests does slowly.
    private func waitForTheMap(of row: XCUIElement) {
        for _ in 0..<60 where !hasMap(row) { sleep(1) }
        XCTAssertTrue(hasMap(row))
    }

    /// Without its map the square at the start of the row has one color.
    private func hasMap(_ row: XCUIElement) -> Bool {
        let image = row.screenshot().image
        let side = 40.0
        let square = CGRect(x: 14, y: (image.size.height - side) / 2, width: side, height: side)
        guard let pixels = try? pixels(of: image, in: square) else { return false }
        return Set(pixels).count > 8
    }

    /// How much of the two pictures differs, from 0 to 1.
    /// The share of the pixels that have changed by more than this.
    private func difference(_ a: UIImage, _ b: UIImage, in part: CGRect, by least: Int = 24) throws -> Double {
        let (a, b) = (try pixels(of: a, in: part), try pixels(of: b, in: part))
        let others = zip(a, b).count { a, b in
            [0, 8, 16].contains { abs(Int(a >> $0 & 255) - Int(b >> $0 & 255)) > least }
        }
        return Double(others) / Double(max(a.count, 1))
    }
}

extension XCTestCase {
    /// One pixel for each point.
    func pixels(of image: UIImage, in part: CGRect) throws -> [UInt32] {
        let (width, height) = (Int(part.width), Int(part.height))
        var pixels = [UInt32](repeating: 0, count: width * height)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(
                CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.translateBy(x: 0, y: Double(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            image.draw(at: CGPoint(x: -part.minX, y: -part.minY))
            UIGraphicsPopContext()
        }
        return pixels
    }
}
