import CryptoKit
import UIKit
import XCTest

/// Photos that other hikers took on a trail, with a folder in place of the service. All of them are drawn here.
@MainActor
final class TrailPhotosUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testShowsReportsAndHides() throws {
        let (edition, hikers) = try world()
        // In no order, and two that the app may not show: on no trail we have, and too far from the trail.
        try hikers.publish(
            [0.7, 0.1, 0.4].map { (Self.ridge, along($0)) } + [
                ("no-such-trail", along(0.2)), (Self.ridge, (45.3, -83.9)),
            ])
        let app = app(edition, hikers)
        app.launch()
        openTheTrail(in: app)
        let first = photos(in: app).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30), "Asked for: \(hikers.asked)")
        bringUp(app.staticTexts["Photos from hikers"], in: app)
        XCTAssertEqual(photos(in: app).count, 3)
        XCTAssertTrue(
            first.label.hasPrefix("Photo from a hiker, on Norway Ridge Pathway, "), first.label)
        XCTAssertTrue(first.label.hasSuffix(", December 2026"), first.label)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
        // The whole list, and then all pictures in its order.
        XCTAssertEqual(hikers.asked.first, "list")
        XCTAssertEqual(hikers.asked.count { $0.hasPrefix("picture") }, 4)
        keepPicture(of: app, "Photos on a trail")

        first.tap()
        let large = app.images["large-trail-photo"].firstMatch
        XCTAssertTrue(large.waitForExistence(timeout: 5))
        XCTAssertEqual(large.value as? String, "1 of 3")
        XCTAssertEqual(app.staticTexts["trail-photo-month"].label, "December 2026")
        sleep(1)
        keepPicture(of: app, "A photo of another hiker")
        app.swipeLeft()
        XCTAssertTrue(large.wait(for: \.words, toEqual: "2 of 3", timeout: 5))

        // Without a connection it is gone all the same, and the report waits.
        let before = hikers.asked
        try hikers.set("offline", true)
        app.buttons["Report this photo"].tap()
        XCTAssertTrue(app.buttons["Somebody can be recognized"].waitForExistence(timeout: 5))
        sleep(1)
        keepPicture(of: app, "Report a photo")
        app.buttons["Somebody can be recognized"].tap()
        XCTAssertTrue(large.wait(for: \.words, toEqual: "2 of 2", timeout: 5))
        XCTAssertEqual(try hikers.onPhone().count, 3)
        try hikers.set("offline", false)
        for _ in 0..<15 where hikers.asked.count < before.count + 2 { sleep(1) }
        let reports = hikers.asked.dropFirst(before.count)
        XCTAssertGreaterThanOrEqual(reports.count, 2)
        XCTAssertTrue(reports.allSatisfy { $0.hasPrefix("report ") && $0.hasSuffix(" person") }, "\(reports)")

        // Hiding asks first, and says nothing to anybody.
        let asked = hikers.asked
        app.buttons["Hide this photo"].tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForExistence(timeout: 5))
        app.buttons["Hide"].tap()
        XCTAssertTrue(large.wait(for: \.words, toEqual: "1 of 1", timeout: 5))
        XCTAssertEqual(hikers.asked, asked)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(large.waitForNonExistence(timeout: 5))
        XCTAssertEqual(photos(in: app).count, 1)

        // For good.
        app.terminate()
        app.launch()
        openTheTrail(in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 30))
        XCTAssertEqual(photos(in: app).count, 1)
        XCTAssertEqual(hikers.asked, asked)
        bringUp(app.staticTexts["Photos from hikers"], in: app)
        first.tap()
        XCTAssertTrue(large.waitForExistence(timeout: 5))
        app.buttons["Hide this photo"].tap()
        XCTAssertTrue(app.buttons["Hide"].waitForExistence(timeout: 5))
        app.buttons["Hide"].tap()
        XCTAssertTrue(large.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Photos from hikers"].exists)
    }

    /// A newer list takes it away while the hiker says why. What they said isn't about the one that shows then.
    func testAReportIsAboutThePhotoThatWasOpen() throws {
        let (edition, hikers) = try world()
        // Each from another month, to tell them apart. Which way round the trail goes is up to the app.
        let ids = try hikers.publish(
            [0.1, 0.4, 0.7].map { (Self.ridge, along($0)) }, months: ["2026-10", "2026-11", "2026-12"])
        let app = app(edition, hikers)
        app.launch()
        openTheTrail(in: app)
        let month = app.staticTexts["trail-photo-month"]
        func shown() throws -> String {
            ids[try XCTUnwrap(["October 2026", "November 2026", "December 2026"].firstIndex(of: month.label))]
        }
        var reported: String?
        let first = photos(in: app).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30), "Asked for: \(hikers.asked)")
        bringUp(app.staticTexts["Photos from hikers"], in: app)
        for _ in 0..<15 where photos(in: app).count < 3 { sleep(1) }
        first.tap()
        let large = app.images["large-trail-photo"].firstMatch
        XCTAssertTrue(large.waitForExistence(timeout: 5))
        for (button, isReport) in [("Report this photo", true), ("Hide this photo", false)] {
            XCTAssertTrue(app.buttons[button].wait(for: \.isHittable, toEqual: true, timeout: 5))
            let asked = hikers.asked.count { $0 == "list" }
            let this = try shown()
            if isReport { reported = this }
            app.buttons[button].tap()
            let act = app.buttons[isReport ? "Somebody can be recognized" : "Hide"]
            XCTAssertTrue(act.waitForExistence(timeout: 5))
            try hikers.takeDown(this)
            XCUIDevice.shared.press(.home)
            sleep(1)
            app.activate()
            for _ in 0..<15 where hikers.asked.count(where: { $0 == "list" }) == asked { sleep(1) }
            sleep(1)
            act.tap()
            XCTAssertTrue(large.wait(for: \.words, toEqual: isReport ? "1 of 2" : "1 of 1", timeout: 5), large.words)
            sleep(2)
            XCTAssertEqual(large.words, isReport ? "1 of 2" : "1 of 1")
            XCTAssertNotEqual(try shown(), this)
        }
        XCTAssertEqual(hikers.asked.filter { $0.hasPrefix("report") }, ["report \(reported ?? "") person"])
    }

    func testTheSignsOnTheMapOpenThem() throws {
        let (edition, hikers) = try world()
        try hikers.publish([0.2, 0.2005, 0.5].map { (Self.ridge, along($0)) })
        // The signs are found by their color.
        let app = app(edition, hikers, ["-colors", "light"])
        app.launch()
        open("Norway Ridge Pathway", in: app)
        let map = app.descendants(matching: .any)["map"].firstMatch
        XCTAssertTrue(
            map.wait(for: \.label, toEqual: "Map of Norway Ridge Pathway, with 3 photos from hikers", timeout: 30),
            map.label)
        lowerThePage(in: app)
        sleep(3)
        keepPicture(of: app, "Photos on the map")
        // Wherever it lies: the finger goes along the trail until one opens.
        let large = app.images["large-trail-photo"].firstMatch
        let picture = app.screenshot().image
        let signs = try signs(in: picture, app)
        XCTAssertFalse(signs.isEmpty)
        for sign in signs where !large.exists {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: sign.x, dy: sign.y)).tap()
            _ = large.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(large.exists)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(large.waitForNonExistence(timeout: 5))
        // From farther away there are none.
        zoomOut(in: app)
        zoomOut(in: app)
        sleep(3)
        keepPicture(of: app, "No photos from far away")
        XCTAssertEqual(try self.signs(in: app.screenshot().image, app), [])
    }

    func testWiFiOnlyAndTurnedOff() throws {
        let (edition, hikers) = try world()
        try hikers.publish([0.2, 0.5].map { (Self.ridge, along($0)) })
        try edition.set("cellular", true)
        let app = app(edition, hikers)
        app.launch()
        openTheTrail(in: app)
        for _ in 0..<20 where hikers.asked.isEmpty { sleep(1) }
        sleep(3)
        XCTAssertEqual(hikers.asked, ["list"])
        XCTAssertFalse(app.staticTexts["Photos from hikers"].exists)
        try edition.set("cellular", false)
        XCTAssertTrue(photos(in: app).firstMatch.waitForExistence(timeout: 20))

        closePages(in: app)
        openSettings(in: app)
        let choice = app.switches["Photos from hikers"].firstMatch
        bringUp(choice, in: app)
        XCTAssertEqual(choice.value as? String, "1")
        XCTAssertTrue(choice.label.contains(" now."), choice.label)
        keepPicture(of: app, "The switch")
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(choice.wait(for: \.words, toEqual: "0", timeout: 5))
        for _ in 0..<10 where try !hikers.onPhone().isEmpty { sleep(1) }
        XCTAssertEqual(try hikers.onPhone(), [])
        XCTAssertFalse(choice.label.contains(" now."), choice.label)
        openTheTrail(in: app)
        sleep(2)
        XCTAssertFalse(app.staticTexts["Photos from hikers"].exists)
        // On again, and they come back. The next test needs it so too.
        closePages(in: app)
        openSettings(in: app)
        bringUp(choice, in: app)
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(choice.wait(for: \.words, toEqual: "1", timeout: 5))
        for _ in 0..<20 where try hikers.onPhone().count < 2 { sleep(1) }
        XCTAssertEqual(try hikers.onPhone().count, 2)
    }

    /// Nothing may be seen of it, and nothing asked for. So it is for everybody now.
    func testSwitchedOffThereIsNothing() throws {
        let (edition, hikers) = try world()
        try hikers.publish([0.2, 0.5].map { (Self.ridge, along($0)) })
        let app = edition.app()
        app.launch()
        openTheTrail(in: app)
        scroll(to: app.staticTexts["Sources"], in: app)
        XCTAssertFalse(app.staticTexts["Photos from hikers"].exists)
        let map = app.descendants(matching: .any)["map"].firstMatch
        XCTAssertFalse(map.label.contains("photo"), map.label)
        closePages(in: app)
        openSettings(in: app)
        XCTAssertFalse(app.switches["Photos from hikers"].exists)
        press("Your data", in: app)
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Photos from hikers'")).firstMatch.exists)
        XCTAssertEqual(hikers.asked, [])
        XCTAssertEqual(try hikers.onPhone(), [])
    }

    // MARK: How smooth it is

    /// Prints how many pictures came late with photos and without any. A simulator can't say how fast an iPhone is, only whether the photos
    /// make a difference. Each twice, as the Mac can be busy with something else for a while.
    func testMeasuresScrollingWithSixtyPhotos() throws {
        for count in [0, 60, 0, 60] {
            let (edition, hikers) = try world()
            try hikers.publish((0..<count).map { (Self.ridge, along(Double($0) / 61)) }, isLarge: true)
            let (app, frames) = (app(edition, hikers), URL.temporaryDirectory.appending(path: "\(UUID()).txt"))
            app.launchEnvironment["FRAMES_TO"] = frames.path
            app.launch()
            openTheTrail(in: app)
            if count > 0 {
                XCTAssertTrue(photos(in: app).firstMatch.waitForExistence(timeout: 60))
                for _ in 0..<30 where try hikers.onPhone().count < count { sleep(1) }
                sleep(2)
            }
            try measure("Page with \(count) photos", frames) {
                let page = app.scrollViews.firstMatch
                for _ in 0..<4 { page.swipeUp(velocity: .fast) }
                for _ in 0..<4 { page.swipeDown(velocity: .fast) }
            }
            guard count > 0 else { continue }
            bringUp(app.staticTexts["Photos from hikers"], in: app)
            let y = photos(in: app).firstMatch.frame.midY / app.frame.height
            try measure("Row of \(count) photos", frames) {
                for (from, to) in Array(repeating: (0.9, 0.1), count: 6) + Array(repeating: (0.1, 0.9), count: 6) {
                    app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y)).press(
                        forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y)),
                        withVelocity: .fast, thenHoldForDuration: 0)
                }
            }
        }
    }

    func testMeasuresTheMapWithThreeHundredMarks() throws {
        for count in [0, 300, 0, 300] {
            let (edition, hikers) = try world()
            try hikers.publish((0..<count).map { (Self.ridge, along(Double($0) / 301)) })
            let (app, frames) = (app(edition, hikers), URL.temporaryDirectory.appending(path: "\(UUID()).txt"))
            app.launchEnvironment["FRAMES_TO"] = frames.path
            app.launchEnvironment["PHOTOS_MOST"] = "300"
            app.launch()
            open("Norway Ridge Pathway", in: app)
            let map = app.descendants(matching: .any)["map"].firstMatch
            if count > 0 {
                XCTAssertTrue(
                    map.wait(
                        for: \.label, toEqual: "Map of Norway Ridge Pathway, with \(count) photos from hikers",
                        timeout: 90), map.label)
            }
            lowerThePage(in: app)
            sleep(3)
            try measure("Map with \(count) photos", frames) {
                for _ in 0..<3 {
                    app.swipeLeft(velocity: .fast)
                    app.swipeRight(velocity: .fast)
                }
                zoomIn(in: app)
                for _ in 0..<2 {
                    app.swipeLeft(velocity: .fast)
                    app.swipeRight(velocity: .fast)
                }
                zoomOut(in: app)
            }
            if count > 0 { keepPicture(of: app, "300 photos on the map") }
        }
    }

    private func measure(_ what: String, _ file: URL, _ act: () -> Void) throws {
        func lines() throws -> [[Int]] {
            try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { line in
                line.split(separator: " ").compactMap { Int($0) }
            }
        }
        sleep(1)
        let before = try lines().count
        act()
        sleep(1)
        let new = try lines().dropFirst(before).filter { $0.count == 3 }
        let (all, late) = (new.reduce(0) { $0 + $1[0] }, new.reduce(0) { $0 + $1[1] })
        let longest = new.map { $0[2] }.max() ?? 0
        let text = "MEASURED \(what): \(all) frames in \(new.count) s, \(late) late, longest wait \(longest) ms"
        print(text)
        add(XCTAttachment(string: text))
        XCTAssertGreaterThan(all, 0)
    }
}

@MainActor
extension AccessibilityUITests {
    /// Photos of other hikers on a trail, on the map and large, and what Settings says about them.
    func testScreensOfTrailPhotos() throws { try auditTrailPhotos("L", "light") }
    func testScreensOfTrailPhotosInTheDark() throws { try auditTrailPhotos("L", "dark") }
    func testScreensOfTrailPhotosWithTheLargestText() throws { try auditTrailPhotos("AccessibilityXXXL", "light") }

    private func auditTrailPhotos(_ textSize: String, _ colors: String) throws {
        let (edition, hikers) = try world()
        try hikers.publish((0..<9).map { (Self.ridge, along(0.03 + Double($0) * 0.1)) })
        let app = app(
            edition, hikers,
            ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors])
        app.launch()
        func check(_ screen: String, isSheet: Bool = false) throws {
            sleep(2)
            keepPicture(of: app, "\(screen), \(colors), \(textSize)")
            try audit(app, "\(screen), \(colors), \(textSize)", isSheet: isSheet)
        }
        open("Norway Ridge Pathway", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["map"].firstMatch.wait(
                for: \.label, toEqual: "Map of Norway Ridge Pathway, with 9 photos from hikers", timeout: 30))
        if textSize == "L" {
            lowerThePage(in: app)
            try check("Trail photos on the map")
        }
        raiseTheSheet(in: app)
        let title = app.staticTexts["Photos from hikers"]
        bringUp(title, in: app)
        try check("Trail photos")
        bringUp(title, in: app)
        photos(in: app).firstMatch.tap()
        XCTAssertTrue(app.images["large-trail-photo"].firstMatch.waitForExistence(timeout: 5))
        try check("Trail photo")
        if textSize != "L" {
            app.scrollViews.containing(.button, identifier: "Report this photo").firstMatch.swipeUp()
            try check("Trail photo, its end")
        }
        app.buttons["Hide this photo"].tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForExistence(timeout: 5))
        try check("Hide a trail photo", isSheet: true)
        app.buttons["Keep it"].tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForNonExistence(timeout: 5))
        app.buttons["Report this photo"].tap()
        XCTAssertTrue(app.buttons["A child is in it"].waitForExistence(timeout: 5))
        try check("Report a trail photo", isSheet: true)
        for _ in 0..<8 where !app.buttons["Don’t report it"].isHittable { app.swipeUp(velocity: .slow) }
        app.buttons["Don’t report it"].tap()
        XCTAssertTrue(app.buttons["A child is in it"].waitForNonExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        closePages(in: app)
        openSettings(in: app)
        let choice = app.switches["Photos from hikers"].firstMatch
        bringUp(choice, in: app)
        try check("Settings with trail photos")
        press("Maps on this iPhone", in: app)
        XCTAssertTrue(app.staticTexts["photo-space"].waitForExistence(timeout: 5))
        try check("Maps with trail photos")
        app.buttons["Back to Settings"].firstMatch.tap()
        press("Your data", in: app)
        bringUp(
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photos from hikers'"))
                .firstMatch, in: app)
        try check("Your data with trail photos")
    }
}

extension XCUIElement {
    fileprivate var words: String { value as? String ?? "" }
}

@MainActor
extension XCTestCase {
    // MARK: Steps

    fileprivate static var ridge: String { "norway-ridge-pathway" }

    /// This far along the walk of these tests, from 0 to 1.
    fileprivate func along(_ share: Double) -> Place {
        let places = Self.loop
        let lengths = zip(places, places.dropFirst()).map { from, to in
            hypot((to.latitude - from.latitude) * 111_195, (to.longitude - from.longitude) * 78_600)
        }
        var left = lengths.reduce(0, +) * share
        for (index, length) in lengths.enumerated() {
            if left <= length, length > 0 {
                let (from, to) = (places[index], places[index + 1])
                return (
                    from.latitude + (to.latitude - from.latitude) * left / length,
                    from.longitude + (to.longitude - from.longitude) * left / length
                )
            }
            left -= length
        }
        return places[places.count - 1]
    }

    fileprivate func world() throws -> (TestEdition, TestTrailPhotos) {
        let edition = try TestEdition()
        addTeardownBlock { @MainActor in edition.remove() }
        return (edition, try TestTrailPhotos(next: edition))
    }

    fileprivate func app(_ edition: TestEdition, _ hikers: TestTrailPhotos, _ arguments: [String] = [])
        -> XCUIApplication
    {
        let app = edition.app(arguments)
        hikers.use(in: app)
        return app
    }

    fileprivate func openTheTrail(in app: XCUIApplication) {
        open("Norway Ridge Pathway", in: app)
        raiseTheSheet(in: app)
    }

    fileprivate func photos(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "trail-photo")
    }

    /// So low that most of the map can be seen.
    fileprivate func lowerThePage(in app: XCUIApplication) {
        sheet(in: app).swipeDown()
        sleep(1)
    }

    /// On the map above the page. A pinch of the whole map would be one of the page too.
    fileprivate func zoomOut(in app: XCUIApplication) { pinch(from: 250, to: 60, in: app) }
    fileprivate func zoomIn(in app: XCUIApplication) { pinch(from: 60, to: 250, in: app) }
    private func pinch(from: Double, to: Double, in app: XCUIApplication) {
        let place = CGPoint(x: app.frame.midX, y: app.frame.height * 0.35)
        Fingers.move(Fingers.pinch(at: place, from: from, to: to, takes: 0.5), for: self)
        sleep(1)
    }

    /// The middles of the small cameras, by their color on the upper part of the map. Words have the same, so there can be others too.
    fileprivate func signs(in image: UIImage, _ app: XCUIApplication) throws -> [CGPoint] {
        let part = CGRect(x: 0, y: 110, width: app.frame.width - 70, height: app.frame.height * 0.5)
        let (pixels, wide) = (try pixels(of: image, in: part), Int(part.width))
        func isSoft(_ x: Int, _ y: Int) -> Bool {
            let pixel = pixels[y * wide + x]
            return zip([0, 8, 16], [0x3C, 0x51, 0x55]).allSatisfy { abs(Int(pixel >> $0 & 255) - $1) < 26 }
        }
        var found: [CGPoint] = []
        for y in stride(from: 0, to: Int(part.height) - 12, by: 3) {
            for x in stride(from: 0, to: wide - 17, by: 3) {
                let count = (0..<12).reduce(0) { sum, dy in sum + (0..<17).count { isSoft(x + $0, y + dy) } }
                let middle = CGPoint(x: part.minX + Double(x) + 8.5, y: part.minY + Double(y) + 6)
                if count > 105, !found.contains(where: { hypot($0.x - middle.x, $0.y - middle.y) < 24 }) {
                    found.append(middle)
                }
            }
        }
        return found
    }
}

/// The folder that is there in place of the service. `TestPhotoBox` in the app is the other side.
@MainActor
struct TestTrailPhotos {
    private let folder: URL
    private let phone: URL

    init(next edition: TestEdition) throws {
        let test = edition.folder.deletingLastPathComponent()
        folder = test.appending(path: "TrailPhotos", directoryHint: .isDirectory)
        phone = test.appending(path: "TrailPhotosOnPhone", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try publish([])
    }

    func use(in app: XCUIApplication) {
        app.launchEnvironment["PHOTOS_TO"] = folder.path
        app.launchEnvironment["PHOTOS_PAUSE"] = "2"
    }

    func set(_ mark: String, _ isOn: Bool) throws {
        let mark = folder.appending(path: mark)
        if isOn { try Data().write(to: mark) } else { try? FileManager.default.removeItem(at: mark) }
    }

    /// What the app has asked for.
    var asked: [String] {
        ((try? String(contentsOf: folder.appending(path: "asked.txt"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    /// The pictures that are on the iPhone.
    func onPhone() throws -> [String] {
        let pictures = phone.appending(path: "Pictures").path
        guard FileManager.default.fileExists(atPath: pictures) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: pictures)
    }

    /// In place of the list that was there. Gives their IDs.
    @discardableResult
    func publish(
        _ photos: [(trail: String, place: XCTestCase.Place)], isLarge: Bool = false, months: [String] = []
    ) throws -> [String] {
        let entries = try photos.enumerated().map { index, photo -> [String: Any] in
            let size =
                index.isMultiple(of: 3) ? CGSize(width: 960, height: 1280) : CGSize(width: 1280, height: 960)
            let data = Self.picture(index, isLarge ? size : CGSize(width: size.width / 2, height: size.height / 2))
            let id = UUID().uuidString.replacing("-", with: "").lowercased()
            try data.write(to: folder.appending(path: "\(id).jpg"))
            let shown = isLarge ? size : CGSize(width: size.width / 2, height: size.height / 2)
            return [
                "id": id, "trail": photo.trail,
                "at": [photo.place.latitude, photo.place.longitude].map { ($0 * 10_000).rounded() / 10_000 },
                "month": months.indices.contains(index) ? months[index] : "2026-12",
                "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                "bytes": data.count, "width": Int(shown.width), "height": Int(shown.height),
            ]
        }
        try write(entries)
        return entries.compactMap { $0["id"] as? String }
    }

    private var list: URL { folder.appending(path: "list.json") }
    private func write(_ entries: [[String: Any]]) throws {
        let list: [String: Any] = [
            "format": 1, "mark": "test", "number": Int(Date.now.timeIntervalSince1970 * 1000), "photos": entries,
        ]
        try JSONSerialization.data(withJSONObject: list).write(to: self.list)
    }

    /// The next list is without it, and the app gets that as soon as it comes to the front.
    func takeDown(_ id: String) throws {
        let old = try JSONSerialization.jsonObject(with: Data(contentsOf: list)) as? [String: Any]
        let entries = try XCTUnwrap(old?["photos"] as? [[String: Any]])
        try write(entries.filter { $0["id"] as? String != id })
        try FileManager.default.setAttributes(
            [.modificationDate: Date.now.addingTimeInterval(-200_000)],
            ofItemAtPath: phone.appending(path: "list.json").path)
    }

    /// Trees by a lake, in other colors each time.
    private static func picture(_ index: Int, _ size: CGSize) -> Data {
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.preferredRange) = (1, .standard)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.7) { context in
            func color(_ hue: Double, _ much: Double, _ light: Double) -> UIColor {
                UIColor(
                    hue: (hue + Double(index) * 0.021).truncatingRemainder(dividingBy: 1), saturation: much,
                    brightness: light, alpha: 1)
            }
            color(0.53, 0.3, 0.95).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            color(0.57, 0.55, 0.65).setFill()
            context.fill(CGRect(x: 0, y: size.height * 0.7, width: size.width, height: size.height * 0.3))
            for tree in 0..<14 {
                let x = size.width * (Double(tree) + 0.5) / 14
                let high = size.height * (0.25 + 0.09 * Double((tree * 7 + index) % 5))
                color(0.33, 0.5, 0.3 + 0.04 * Double(tree % 4)).setFill()
                let path = UIBezierPath()
                path.move(to: CGPoint(x: x, y: size.height * 0.74 - high))
                path.addLine(to: CGPoint(x: x + size.width / 22, y: size.height * 0.74))
                path.addLine(to: CGPoint(x: x - size.width / 22, y: size.height * 0.74))
                path.close()
                path.fill()
            }
        }
    }
}
