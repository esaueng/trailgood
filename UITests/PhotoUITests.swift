import CoreGraphics
import ImageIO
import UIKit
import XCTest

/// The hiker's own photos of a finished hike. Each test draws its pictures, and the app adds them without the system's picker, but for
/// the one test of that.
@MainActor
final class PhotoUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testAddsLooksAndRemoves() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        // One that says nothing, and one that can't be had.
        try use(photos: [(0.2, ""), (0.5, ""), (0.8, ""), (nil, ""), (0.6, "cloud")], in: app)
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(4, of: 4, in: app).waitForExistence(timeout: 30))
        XCTAssertTrue(said("Couldn’t load 1 photo", in: app).exists)
        XCTAssertTrue(said("1 of them has no place on the map", in: app).exists)
        XCTAssertTrue(small(1, of: 4, in: app).label.hasSuffix("miles in"), small(1, of: 4, in: app).label)

        // The picture is there, and swiping goes to the next one.
        small(1, of: 4, in: app).tap()
        let large = app.images["large-photo"].firstMatch
        XCTAssertTrue(large.waitForExistence(timeout: 5))
        XCTAssertEqual(large.label, "Photo 1 of 4")
        let first = app.staticTexts["photo-place"].label
        XCTAssertTrue(first.hasSuffix("mi in"), first)
        app.swipeLeft()
        XCTAssertTrue(large.wait(for: \.label, toEqual: "Photo 2 of 4", timeout: 5))
        XCTAssertNotEqual(app.staticTexts["photo-place"].label, first)
        app.swipeLeft()
        app.swipeLeft()
        XCTAssertTrue(large.wait(for: \.label, toEqual: "Photo 4 of 4", timeout: 5))
        XCTAssertTrue(app.staticTexts["photo-place"].label.hasPrefix("We don’t know where"))

        // Only after the question.
        app.buttons["Remove this photo"].tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForExistence(timeout: 5))
        app.buttons["Keep it"].tap()
        XCTAssertEqual(large.label, "Photo 4 of 4")
        remove(in: app)
        XCTAssertTrue(large.wait(for: \.label, toEqual: "Photo 3 of 3", timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(small(3, of: 3, in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(said("no place on the map", in: app).exists)
        XCTAssertEqual(try files(of: edition).count, 6)

        // Still there after a restart. The same ones don't come twice.
        app.terminate()
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        XCTAssertTrue(small(3, of: 3, in: app).waitForExistence(timeout: 10))
        addPhotos(in: app)
        XCTAssertTrue(said("3 photos were already here", in: app).waitForExistence(timeout: 30))
        XCTAssertTrue(small(4, of: 4, in: app).exists)

        // Without the last one the page is as at first.
        small(1, of: 4, in: app).tap()
        for left in [3, 2, 1] {
            remove(in: app)
            XCTAssertTrue(large.wait(for: \.label, toEqual: "Photo 1 of \(left)", timeout: 5))
        }
        remove(in: app)
        XCTAssertTrue(large.waitForNonExistence(timeout: 5))
        XCTAssertTrue(add(in: app).label.hasPrefix("Add photos"))
        XCTAssertEqual(try files(of: edition), [])
    }

    func testThePicturesOnTheMapOpen() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        try use(photos: [(0.45, ""), (0.4505, "")], in: app)
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(2, of: 2, in: app).waitForExistence(timeout: 30))
        let map = app.descendants(matching: .any)["map"].firstMatch
        XCTAssertEqual(map.label, "Map of where you walked, with 2 photos")

        // With the sheet low all of the walk is over it, and the two are one sign.
        for _ in 0..<4 where sheet(in: app).value as? String != "Low" {
            sheet(in: app).swipeDown()
            sleep(1)
        }
        sleep(3)
        let sign = try XCTUnwrap(patch(of: Self.signColor, in: app.screenshot().image), "No picture on the map")
        app.coordinate(withNormalizedOffset: CGVector(dx: sign.middle.x, dy: sign.middle.y)).tap()
        let large = app.images["large-photo"].firstMatch
        XCTAssertTrue(large.waitForExistence(timeout: 5))
        XCTAssertEqual(large.label, "Photo 1 of 2")
    }

    /// They come in one after the other, and the next one came before the picture of the last was on the map. That stayed empty.
    func testEachOnTheMapHasItsPicture() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        try use(photos: [0.1, 0.3, 0.5, 0.7].map { ($0, "") }, in: app)
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(4, of: 4, in: app).waitForExistence(timeout: 30))
        for _ in 0..<4 where sheet(in: app).value as? String != "Low" {
            sheet(in: app).swipeDown()
            sleep(1)
        }
        sleep(3)
        keepPicture(of: app, "pictures on the map")
        let signs = try XCTUnwrap(patch(of: Self.signColor, in: app.screenshot().image))
        // Each is 35 points across within its edge.
        XCTAssertGreaterThan(signs.size, 3.5 * .pi * 17.5 * 17.5)
    }

    func testStopsAndGoesWithTheHike() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        try use(photos: [(0.2, ""), (0.5, "slow"), (0.8, "")], in: app)
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        add(in: app).tap()
        let state = app.staticTexts["adding-photos"]
        XCTAssertTrue(state.waitForExistence(timeout: 5))
        XCTAssertTrue(state.wait(for: \.label, toEqual: "Adding photo 2 of 3", timeout: 10))
        app.buttons["Stop"].tap()
        XCTAssertTrue(state.waitForNonExistence(timeout: 5))
        XCTAssertTrue(small(1, of: 1, in: app).exists)

        // Closed in the middle of it, nothing is half there.
        add(in: app).tap()
        XCTAssertTrue(state.wait(for: \.label, toEqual: "Adding photo 2 of 3", timeout: 10))
        app.terminate()
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        XCTAssertTrue(small(1, of: 1, in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(try files(of: edition).count, 2)

        app.buttons["Delete this hike"].tap()
        XCTAssertTrue(said("The photo in it is deleted too", in: app).waitForExistence(timeout: 5))
        app.buttons["Delete"].firstMatch.tap()
        for _ in 0..<10 where try !files(of: edition).isEmpty { sleep(1) }
        XCTAssertEqual(try files(of: edition), [])
    }

    /// The file from the watch comes while the page is open: the hiker had walked back too, and had taken the second photo then.
    func testGetTheirPlacesWhenMoreOfTheHikeComes() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        try use(photos: [(0.3, ""), (1.6, "")], in: app)
        let sign = URL.temporaryDirectory.appending(path: "Back-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: sign) }
        app.launchEnvironment["WALKS_BACK_ON"] = sign.path
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(2, of: 2, in: app).waitForExistence(timeout: 30))
        XCTAssertTrue(said("1 of them has no place on the map", in: app).exists)
        let map = app.descendants(matching: .any)["map"].firstMatch
        XCTAssertEqual(map.label, "Map of where you walked, with 1 photo")
        let first = small(1, of: 2, in: app).label

        try Data().write(to: sign)
        XCTAssertTrue(map.wait(for: \.label, toEqual: "Map of where you walked, with 2 photos", timeout: 20))
        XCTAssertFalse(said("no place on the map", in: app).exists)
        XCTAssertEqual(small(1, of: 2, in: app).label, first)
        XCTAssertTrue(small(2, of: 2, in: app).label.hasSuffix("miles in"), small(2, of: 2, in: app).label)
        keepPicture(of: app, "More of the hike has come")
    }

    /// They still come in when the page with the total is open, and the question says all that go.
    func testTheQuestionCountsThoseThatCameSince() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        try use(photos: [0.1, 0.3, 0.5, 0.7, 0.9].map { ($0, "slow") }, in: app)
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        let add = add(in: app)
        XCTAssertTrue(add.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        reveal(add, in: app)
        add.tap()
        openData(in: app)
        XCTAssertTrue(
            total(0, in: app).exists || total(1, in: app).exists || total(2, in: app).exists || total(3, in: app).exists
        )
        let delete = app.buttons["Delete all hikes"]
        scroll(to: delete, in: app)
        // By itself, with nothing opened again.
        for _ in 0..<30 where !total(5, in: app).exists { sleep(1) }
        XCTAssertTrue(total(5, in: app).exists)
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'Your photos aren’t in it'")).firstMatch.exists)
        delete.tap()
        XCTAssertTrue(said("The 5 photos in them are deleted too", in: app).waitForExistence(timeout: 5))
        app.buttons["Keep them"].tap()
    }

    private func openData(in app: XCUIApplication) {
        go(to: "hikes", in: app)
        app.buttons["Settings"].firstMatch.tap()
        let data = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your data'")).firstMatch
        scroll(to: data, in: app)
        data.tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Photos, '")).firstMatch
                .waitForExistence(timeout: 10))
    }

    private func total(_ count: Int, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(
            NSPredicate(
                format: "label BEGINSWITH 'Photos, ' AND label CONTAINS %@", count == 0 ? ", None" : ", \(count), ")
        ).firstMatch
    }

    func testYourDataCountsThem() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        try use(photos: [(0.2, ""), (0.5, "")], in: app)
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(2, of: 2, in: app).waitForExistence(timeout: 30))
        openData(in: app)
        XCTAssertTrue(total(2, in: app).waitForExistence(timeout: 10))
        let delete = app.buttons["Delete all hikes"]
        scroll(to: delete, in: app)
        delete.tap()
        XCTAssertTrue(said("The 2 photos in them are deleted too", in: app).waitForExistence(timeout: 5))
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["data-result"].waitForExistence(timeout: 15))
        XCTAssertEqual(try files(of: edition), [])
    }

    /// With the photos that every simulator has. They are from another time and place.
    func testTheSystemsPicker() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        let add = add(in: app)
        reveal(add, in: app)
        add.tap()
        // As iOS names those in its picker. The first time it takes a while to open.
        let photo = app.images.matching(identifier: "PXGGridLayout-Info")
        XCTAssertTrue(photo.firstMatch.waitForExistence(timeout: 60))
        keepPicture(of: app, "the picker")
        // No question for the photo library has come.
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        photo.element(boundBy: 0).tap()
        photo.element(boundBy: 1).tap()
        let done = app.buttons.matching(NSPredicate(format: "label IN {'Add', 'Done'}")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(small(2, of: 2, in: app).waitForExistence(timeout: 30))
        XCTAssertTrue(said("They have no place on the map", in: app).exists)
        XCTAssertEqual(try files(of: edition).count, 4)
    }
}

/// Also for the checks of accessibility and for the pictures.
@MainActor
extension XCTestCase {
    /// Of the drawn pictures, as no map has it.
    static var signColor: (red: Double, green: Double, blue: Double) { (0.85, 0.15, 0.75) }

    /// Gives the app pictures to add. Each was taken at a share of the time of the hike, or doesn't say when.
    func use(photos: [(at: Double?, name: String)], isPlain: Bool = true, in app: XCUIApplication) throws {
        let folder = URL.temporaryDirectory.appending(path: "Photos-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for (index, photo) in photos.enumerated() {
            let file = folder.appending(path: String(format: "%02d%@.jpg", index, photo.name))
            try draw(index, isPlain: isPlain, at: photo.at, to: file)
        }
        app.launchEnvironment["PHOTOS_FROM"] = folder.path
    }

    private func draw(_ index: Int, isPlain: Bool, at share: Double?, to url: URL) throws {
        let size = index.isMultiple(of: 3) ? CGSize(width: 900, height: 1200) : CGSize(width: 1200, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            isPlain ? drawPlain(index, size) : drawLake(index, size, context.cgContext)
        }
        var properties: [CFString: Any] = [:]
        if let share {
            // The hike of the tests began two days before the app was opened the first time: a fix every 2 s at 1.3 m/s.
            let length = zip(Self.loop, Self.loop.dropFirst()).map { from, to in
                hypot((to.latitude - from.latitude) * 111_195, (to.longitude - from.longitude) * 78_600)
            }.reduce(0, +)
            let time = DateFormatter()
            (time.locale, time.timeZone) = (Locale(identifier: "en_US_POSIX"), TimeZone(secondsFromGMT: 0))
            time.dateFormat = "yyyy:MM:dd HH:mm:ss"
            let taken = Date.now.addingTimeInterval(-2 * 86_400 + share * length / 1.3)
            properties[kCGImagePropertyExifDictionary] = [
                "DateTimeOriginal": time.string(from: taken), "OffsetTimeOriginal": "+00:00",
            ]
        }
        let file = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(image.cgImage), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(file))
    }

    private func drawPlain(_ index: Int, _ size: CGSize) {
        let color = Self.signColor
        UIColor(red: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        // Each is another picture.
        UIColor.white.setFill()
        UIRectFill(CGRect(x: 20 + 30 * index, y: 20, width: 20, height: 20))
    }

    /// Hills over a lake, in other colors each time.
    private func drawLake(_ index: Int, _ size: CGSize, _ context: CGContext) {
        func color(_ hue: Double, _ much: Double, _ light: Double) -> UIColor {
            UIColor(
                hue: (hue + Double(index) * 0.037).truncatingRemainder(dividingBy: 1), saturation: much,
                brightness: light, alpha: 1)
        }
        color(0.55, 0.35, 0.95).setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        color(0.13, 0.5, 1).setFill()
        let sun = size.width * (0.2 + 0.06 * Double(index % 10))
        context.fillEllipse(in: CGRect(x: sun, y: size.height * 0.14, width: 130, height: 130))
        for (hill, light) in [0.62, 0.48, 0.34].enumerated() {
            color(0.33, 0.5, light).setFill()
            let (path, base) = (UIBezierPath(), size.height * (0.42 + 0.09 * Double(hill)))
            path.move(to: CGPoint(x: 0, y: size.height))
            for x in stride(from: 0.0, through: size.width, by: 20) {
                path.addLine(
                    to: CGPoint(x: x, y: base + 55 * sin(x / 150 + Double(index * 2 + hill * 3))))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.close()
            path.fill()
        }
        color(0.57, 0.6, 0.6).setFill()
        UIRectFill(CGRect(x: 0, y: size.height * 0.76, width: size.width, height: size.height * 0.24))
    }

    func add(in app: XCUIApplication) -> XCUIElement { app.buttons["add-photos"].firstMatch }

    func small(_ number: Int, of count: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo \(number) of \(count),")).firstMatch
    }

    func said(_ words: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// Scrolls the page of a hike up or down until the middle of this is between the handle and "Delete this hike".
    func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        let (top, end) = (sheet(in: app).frame.maxY + 20, app.buttons["Delete this hike"].frame.minY - 20)
        for _ in 0..<20 {
            let away = element.frame.midY - (top + end) / 2
            if abs(away) < (end - top) / 2 - 30 { return }
            let way = min(max(away, 60 - (end - top)), end - top - 60)
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: 8, dy: way > 0 ? end - 10 : top + 10))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -way)), withVelocity: .default,
                thenHoldForDuration: 0.2)
        }
        XCTFail("It doesn’t come into sight")
    }

    /// Until all that can come in are in.
    func addPhotos(in app: XCUIApplication) {
        let add = add(in: app)
        XCTAssertTrue(add.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        reveal(add, in: app)
        add.tap()
        XCTAssertTrue(app.staticTexts["adding-photos"].waitForNonExistence(timeout: 60))
    }

    func remove(in app: XCUIApplication) {
        app.buttons["Remove this photo"].tap()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5))
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForNonExistence(timeout: 5))
    }

    /// The files of all photos that the app has written.
    func files(of edition: TestEdition) throws -> [String] {
        let hikes = edition.folder.deletingLastPathComponent().appending(path: "Hikes").path
        return (FileManager.default.enumerator(atPath: hikes)?.allObjects as? [String] ?? [])
            .filter { $0.hasSuffix("/photo.jpg") || $0.hasSuffix("/about.json") }
    }

    /// Everything in this color: its middle, as shares of the picture, and how large it is, square points.
    func patch(
        of color: (red: Double, green: Double, blue: Double), in image: UIImage
    ) -> (middle: CGPoint, size: Double)? {
        guard let image = image.cgImage else { return nil }
        let (width, height) = (image.width / 3, image.height / 3)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var (x, y, count) = (0, 0, 0)
        for index in 0..<width * height {
            let wanted = [color.red, color.green, color.blue]
            let isIt = (0..<3).allSatisfy { abs(Double(pixels[index * 4 + $0]) / 255 - wanted[$0]) < 0.1 }
            if isIt { (x, y, count) = (x + index % width, y + index / width, count + 1) }
        }
        guard count > 100 else { return nil }
        let middle = CGPoint(
            x: Double(x) / Double(count) / Double(width), y: Double(y) / Double(count) / Double(height))
        return (middle, Double(count))
    }
}
