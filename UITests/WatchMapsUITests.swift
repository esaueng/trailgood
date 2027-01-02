import CryptoKit
import XCTest

/// The maps from close up for a watch, in the settings of the iPhone. A simulator has no watch, so a folder stands in for it: there the test
/// says what the watch would, and finds what has come. See `TestWatch`.
@MainActor
final class WatchMapsUITests: XCTestCase {
    private var edition: TestEdition!
    /// Of every region, by its id.
    private var hashes: [String: String] = [:]
    private var watch: URL { edition.folder.deletingLastPathComponent().appending(path: "Watch") }
    private static let wish = "Keep detailed maps on my watch"

    override func setUp() async throws {
        continueAfterFailure = false
        let map = try Data(
            contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
                .appending(path: "../Packages/TrailKit/Tests/TrailKitTests/Map/Fixtures/around.pmtiles").standardized)
        let folder = URL.temporaryDirectory.appending(path: "Maps-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var maps: [String: URL] = [:]
        for (number, region) in try TestEdition.regions().enumerated() {
            // No two regions have the same one.
            let data = map + Data(repeating: 0, count: number + 1)
            maps[region] = folder.appending(path: region)
            try data.write(to: folder.appending(path: region))
            hashes[region] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        XCTAssertEqual(maps.count, 13)
        edition = try TestEdition(watchMaps: maps)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)
        addTeardownBlock { @MainActor [edition] in
            edition?.remove()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func app(_ arguments: [String] = []) -> XCUIApplication {
        let app = edition.app(["-hasWatch", "YES"] + arguments)
        app.launchEnvironment["WATCH_AT"] = watch.path
        return app
    }

    /// What the watch says: it has the maps of the first so many regions, and wants the rest.
    private func say(_ there: Int, room: Int = 200, wantsThem: Bool = true) throws {
        let regions = hashes.sorted { $0.key < $1.key }
        let has = Dictionary(uniqueKeysWithValues: regions.prefix(there).map { ($0.key, $0.value) })
        let word: [String: Any] = [
            "has": has, "wants": wantsThem ? regions.dropFirst(there).map(\.value) : [], "room": room,
        ]
        try JSONSerialization.data(withJSONObject: word).write(
            to: watch.appending(path: "word.json"), options: .atomic)
    }

    /// The hashes of what has come to the watch.
    private var arrived: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: watch.appending(path: "arrived").path)) ?? [])
    }

    private func wait(_ what: String, for done: @escaping () -> Bool) {
        let result = XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in done() }, object: nil)], timeout: 20)
        XCTAssertEqual(result, .completed, what)
    }

    /// The line with how it stands.
    private func line(_ app: XCUIApplication, _ value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Detailed maps' AND label CONTAINS %@", value)
        ).firstMatch
    }

    private func picture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        (shot.name, shot.lifetime) = (name, .keepAlways)
        add(shot)
    }

    func testTheWatchGetsItsMapsByItself() throws {
        let app = app()
        try edition.set("cellular", true)
        app.launch()
        openSettings("Apple Watch", in: app)
        XCTAssertTrue(line(app, "Not known yet").waitForExistence(timeout: 10), app.debugDescription)
        try say(0)
        XCTAssertTrue(line(app, "Waiting for Wi").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(arrived, [])

        // One after the other, and the page counts only what the watch says that it has.
        try edition.set("cellular", false)
        wait("All maps") { self.arrived == Set(self.hashes.values) }
        XCTAssertTrue(line(app, "None").exists, app.debugDescription)
        try say(5)
        XCTAssertTrue(line(app, "5 of 13 regions").waitForExistence(timeout: 10), app.debugDescription)
        try say(13)
        XCTAssertTrue(line(app, "All of Michigan").waitForExistence(timeout: 10), app.debugDescription)

        // Turned off, and it stays so.
        let wish = app.switches[Self.wish].firstMatch
        scroll(to: wish, in: app)
        XCTAssertEqual(wish.value as? String, "1")
        turn(wish)
        XCTAssertEqual(wish.value as? String, "0")
        addTeardownBlock { @MainActor in if wish.exists, wish.value as? String == "0" { self.turn(wish) } }
        XCTAssertTrue(line(app, "They go once").waitForExistence(timeout: 5), app.debugDescription)
        try say(0, wantsThem: false)
        XCTAssertTrue(line(app, "None").waitForExistence(timeout: 10), app.debugDescription)
        app.terminate()
        app.launch()
        openSettings("Apple Watch", in: app)
        scroll(to: wish, in: app)
        XCTAssertEqual(wish.value as? String, "0")
        turn(wish)
        XCTAssertEqual(wish.value as? String, "1")
    }

    func testPictures() throws { try pictures("light", ["-colors", "light"]) }
    func testPicturesInTheDark() throws { try pictures("dark", ["-colors", "dark"]) }
    func testPicturesWithTheLargestText() throws {
        try pictures(
            "largest",
            [
                "-colors", "light", "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ])
    }

    private func pictures(_ name: String, _ arguments: [String]) throws {
        let app = app(arguments)
        try edition.set("offline", true)
        try say(5)
        app.launch()
        openSettings("Apple Watch", in: app)
        for (state, words, change) in [
            ("waiting", "5 of 13", { try self.say(5) }), ("full", "too full", { try self.say(5, room: -35) }),
            ("all", "All of Michigan", { try self.say(13) }),
        ] as [(String, String, () throws -> Void)] {
            try change()
            let line = line(app, words)
            XCTAssertTrue(line.waitForExistence(timeout: 10), app.debugDescription)
            scroll(to: line, in: app)
            sleep(1)
            picture("watch-maps-\(name)-\(state)", app)
        }
        // All of the words of the switch, also with the largest text.
        scroll(to: app.descendants(matching: .any)["Favorites and routes"].firstMatch, in: app)
        sleep(1)
        picture("watch-maps-\(name)-switch", app)
    }
}
