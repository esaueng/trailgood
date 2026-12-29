import XCTest

/// The app closes while it takes in or shows something from the iPhone, for real, and is opened again. What it closed on comes
/// again and would close it each time, as with a file that the system hands over until the app has taken it.
@MainActor
final class WatchOpensAnywayUITests: XCTestCase {
    /// The app closing is one of those that XCTest calls a failure.
    override func setUp() async throws { continueAfterFailure = true }

    private static let notOpened = "Newer trails and closures from your iPhone couldn’t be opened."

    /// - Parameters:
    ///   - place: `StepNotes.Place`. The app closes there each time it gets there.
    ///   - prepare: What else the app gets, each time.
    /// - Returns: The app as it opened the second time.
    private func openAgain(
        after place: String, with edition: TestEdition, largeText: Bool = false,
        _ prepare: @escaping (XCUIApplication) -> Void = { _ in }
    ) -> XCUIApplication {
        func open() -> XCUIApplication {
            launch(["-withoutLocation", "YES"], largeText: largeText, with: edition) {
                $0.launchEnvironment["TRAILGOOD_STOP_AT"] = place
                prepare($0)
            }
        }
        var app = XCUIApplication()
        // It can close before XCTest thinks it is open, or after.
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        XCTExpectFailure("The app is told to close", options: options) {
            app = open()
            for _ in 0..<60 where app.state != .notRunning { usleep(500_000) }
        }
        XCTAssertEqual(app.state, .notRunning, "It didn't close at \(place)")
        // It was in front, and knew that.
        let steps = URL(filePath: (app.launchEnvironment["TRAILS_ROOT"] ?? "") + "-steps")
        let notes = (try? FileManager.default.contentsOfDirectory(at: steps, includingPropertiesForKeys: nil)) ?? []
        let last = notes.filter { $0.lastPathComponent != "aside" }
            .max { ($0.lastPathComponent as NSString).integerValue < ($1.lastPathComponent as NSString).integerValue }
        let note = last.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "none"
        print("NOTE", place, note.split(separator: "\n"))
        XCTAssertTrue(note.contains("\nfront\n"), note)
        app = open()
        XCTAssertTrue(app.staticTexts["Trails"].waitForExistence(timeout: 20), app.debugDescription)
        // For longer than anything new is watched.
        sleep(4)
        XCTAssertEqual(app.state, .runningForeground)
        return app
    }

    private func edition(daysOldInApp: Double = 3) throws -> TestEdition {
        endAnyHike(launch())
        let edition = try TestEdition(daysOld: 0, daysOldInApp: daysOldInApp)
        addTeardownBlock { @MainActor in edition.remove() }
        return edition
    }

    private func comes(_ app: XCUIApplication) { app.launchEnvironment["TRAILS_SENT"] = "1" }

    /// The trails that came with the app are there, and it says that there are newer ones, wherever it speaks of closures.
    private func hasOlderTrails(_ app: XCUIApplication, name: String, isOld: Bool = false) {
        let said = app.descendants(matching: .any)[isOld ? "old-closures" : "not-opened"].firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(said.label.contains(Self.notOpened), said.label)
        XCTAssertFalse(said.label.contains("get new ones"), said.label)
        picture("opens-anyway-\(name)")
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Northeast Michigan'")), in: app)
    }

    func testAFileThatClosesTheAppWhereItArrives() throws {
        let edition = try edition()
        let app = openAgain(after: "keepTrails", with: edition, comes)
        hasOlderTrails(app, name: "keep")
        // The page of a trail says it too.
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Northeast Michigan'")), in: app).tap()
        sleep(1)
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clear Lake State Park'")), in: app).tap()
        sleep(1)
        reach(app.buttons.matching(NSPredicate(format: "label CONTAINS 'mi'")), in: app).tap()
        let notice = app.descendants(matching: .any)["notice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(notice.label.hasSuffix(Self.notOpened), notice.label)
        picture("opens-anyway-trail")
    }

    func testAFileThatClosesTheAppWhileItIsUnpacked() throws {
        hasOlderTrails(openAgain(after: "unpack", with: try edition(), comes), name: "unpack")
    }

    func testTrailsThatCloseTheAppWhenTheyAreShown() throws {
        // Those that came with the app are old by now.
        let edition = try edition(daysOldInApp: 10)
        hasOlderTrails(openAgain(after: "show", with: edition, comes), name: "show", isOld: true)
    }

    func testTheSentenceWithLargeText() throws {
        let edition = try edition()
        hasOlderTrails(openAgain(after: "show", with: edition, largeText: true, comes), name: "large")
    }

    /// Without anything that closes it, the same file is used.
    func testTheSameFileIsUsedOtherwise() throws {
        let edition = try edition()
        let app = launch(["-withoutLocation", "YES"], with: edition, and: comes)
        XCTAssertTrue(app.staticTexts["Trails"].waitForExistence(timeout: 20), app.debugDescription)
        sleep(4)
        XCTAssertFalse(app.descendants(matching: .any)["not-opened"].exists)
        reach(app.buttons.matching(identifier: "About the data"), in: app, isFar: true).tap()
        let today = Date.now.formatted(.dateTime.month(.abbreviated).day())
        let read = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Closures read on'")).firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 5), app.debugDescription)
        print("READ", read.label, today)
        XCTAssertFalse(read.label.contains(Self.notOpened), read.label)
    }

    func testAListThatClosesTheAppWhenItIsRead() throws { try closesOnTheList("readOwn") }
    func testAListThatClosesTheAppWhereItArrives() throws { try closesOnTheList("keepOwn") }

    /// The trails are the newest, so nothing is said about them.
    private func closesOnTheList(_ place: String) throws {
        let edition = try edition()
        let own = try TestOwnList(
            trails: ["norway-ridge-pathway"], starred: [("Morning walk", Self.trail)], walked: [])
        addTeardownBlock { @MainActor in own.remove() }
        let app = openAgain(after: place, with: edition, own.use)
        XCTAssertFalse(app.staticTexts["Favorites"].exists, app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["not-opened"].exists)
        picture("opens-anyway-\(place)")
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Northeast Michigan'")), in: app)
    }

    /// One route that closes the app takes neither the list nor the other rows along.
    func testARouteThatClosesTheApp() throws {
        let edition = try edition()
        let own = try TestOwnList(
            trails: ["norway-ridge-pathway"], starred: [("Morning walk", Self.trail)], walked: [])
        addTeardownBlock { @MainActor in own.remove() }
        let app = openAgain(after: "lookAtRoutes", with: edition, own.use)
        let row = reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Morning walk'")), in: app)
        XCTAssertTrue(row.label.contains("Can’t check this route"), row.label)
        picture("opens-anyway-route")
    }
}
