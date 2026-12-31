import XCTest

/// The app closes while it takes in or shows something from the iPhone, for real, and is opened again. What it closed on comes
/// again and would close it each time, as with a file that the system hands over until the app has taken it.
@MainActor
final class WatchOpensAnywayUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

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
        var app = open()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 20), "It didn’t close at \(place)")
        // It was in front, and knew that.
        let steps = URL(filePath: (app.launchEnvironment["TRAILS_ROOT"] ?? "") + "-steps")
        let notes = (try? FileManager.default.contentsOfDirectory(at: steps, includingPropertiesForKeys: nil)) ?? []
        let last = notes.filter { $0.lastPathComponent != "aside" }
            .max { ($0.lastPathComponent as NSString).integerValue < ($1.lastPathComponent as NSString).integerValue }
        let note = last.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "none"
        print("NOTE", place, note.split(separator: "\n"))
        XCTAssertTrue(note.contains("\nfront\n"), note)
        app = open()
        // With favorites, or with what couldn't be opened above them, the trails can be below the edge.
        let list = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == 'Favorites' OR identifier IN {'start-anywhere', 'not-opened', 'old-closures'}")
        ).firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 20), app.debugDescription)
        // For longer than anything new is watched.
        sleep(4)
        XCTAssertEqual(app.state, .runningForeground)
        // Nothing is under way any more, and it still knows.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: steps.path)) ?? []
        XCTAssertEqual(names, ["aside"])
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
        readAll(said, in: app, picture: "opens-anyway-\(name)")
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
        readAll(notice, in: app, picture: "opens-anyway-trail")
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

    func testAtATrailheadItComesBeforeTheStart() throws { try standAtATrailhead() }
    func testAtATrailheadItComesBeforeTheStartWithLargeText() throws { try standAtATrailhead(largeText: true) }

    /// One tap starts a hike there, so whoever gets to the button has gone past the sentence, also with VoiceOver.
    private func standAtATrailhead(largeText: Bool = false) throws {
        let edition = try edition()
        let trailhead = Self.trail[0]
        place(trailhead)
        var app = openAgain(after: "unpack", with: edition, comes)
        app = launch(largeText: largeText, with: edition)
        let sentence = app.descendants(matching: .any).matching(identifier: "not-opened")
        XCTAssertTrue(sentence.firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        // Without a place there is no trailhead. The start without a trail comes after the sentence all the same.
        let anywhere = app.descendants(matching: .any)["start-anywhere"].firstMatch
        let start = app.buttons["Start hike"].firstMatch
        if !start.exists, anywhere.exists {
            XCTAssertLessThanOrEqual(sentence.firstMatch.frame.maxY, anywhere.frame.minY + 1)
        }
        if !start.waitForExistence(timeout: 8), !app.buttons.matching(identifier: "Start hike").firstMatch.exists {
            reach(app.buttons.matching(identifier: "Show the nearest first"), in: app, isFar: true).tap()
            app.swipeDown(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
        allow(in: app, standingAt: trailhead) { start.exists }
        XCTAssertEqual(sentence.count, 1, app.debugDescription)
        let said = sentence.firstMatch
        XCTAssertTrue(said.label.contains(Self.notOpened) && said.label.contains("These are from"), said.label)
        XCTAssertLessThanOrEqual(said.frame.maxY, start.frame.minY, "The button comes first")
        // As VoiceOver goes over them.
        let order = app.descendants(matching: .any).allElementsBoundByIndex
        let (first, second) = (
            order.firstIndex { $0.identifier == "not-opened" }, order.firstIndex { $0.label == "Start hike" }
        )
        XCTAssertLessThan(try XCTUnwrap(first), try XCTUnwrap(second))
        readAll(said, in: app, picture: "opens-anyway-here\(largeText ? "-large" : "")")
        reach(app.buttons.matching(identifier: "Start hike"), in: app)
        picture("opens-anyway-here-start\(largeText ? "-large" : "")")
    }

    /// Without anything that closes it, the same file is used.
    func testTheSameFileIsUsedOtherwise() throws {
        let edition = try edition()
        let app = launch(["-withoutLocation", "YES"], with: edition, and: comes)
        XCTAssertTrue(app.buttons["start-anywhere"].waitForExistence(timeout: 20), app.debugDescription)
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
        XCTAssertFalse(app.descendants(matching: .any)["Favorites"].exists, app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["not-opened"].exists)
        picture("opens-anyway-\(place)")
        reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Northeast Michigan'")), in: app)
    }

    /// Another list comes while the hiker is further down, where nothing moves for it. Until it was really on the screen the one from
    /// before stays, to go back to.
    func testAListThatComesFurtherDownIsNotTakenForSeen() throws {
        let edition = try edition()
        let star = ("Morning walk", Self.trail)
        let own = try TestOwnList(trails: ["norway-ridge-pathway"], starred: [star], walked: [])
        let next = try TestOwnList(trails: [], starred: [("Evening walk", Self.trail)], walked: [])
        addTeardownBlock { @MainActor in
            own.remove()
            next.remove()
        }
        let app = launch(["-withoutLocation", "YES"], with: edition, and: own.use)
        let old = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Morning walk'")).firstMatch
        let new = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Evening walk'")).firstMatch
        XCTAssertTrue(old.waitForExistence(timeout: 20), app.debugDescription)
        sleep(4)
        reach(app.buttons.matching(identifier: "About the data"), in: app, isFar: true)
        XCTAssertFalse(own.hasBefore)
        try own.follow(with: next)
        for _ in 0..<40 where !own.hasBefore { usleep(250_000) }
        XCTAssertTrue(own.hasBefore, "It never came")
        // Longer than anything new is watched.
        sleep(5)
        XCTAssertTrue(own.hasBefore, "Nobody has seen the new one")
        for _ in 0..<12 where !new.exists { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(new.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(old.exists)
        for _ in 0..<20 where own.hasBefore { usleep(500_000) }
        XCTAssertFalse(own.hasBefore, "It was on the screen")
        picture("opens-anyway-next-list")
    }

    /// The hiker is told at each start, and it stands with the buttons for as long as the hike lasts.
    func testAHikeWithoutItsTrailSaysSoAtEachStart() { loseTheTrail() }
    func testAHikeWithoutItsTrailSaysSoWithLargeText() { loseTheTrail(largeText: true) }

    private func loseTheTrail(largeText: Bool = false) {
        let end = largeText ? "-large" : ""
        place(Self.onTrail)
        endAnyHike(launch())
        var app = launch(["-losesItsTrail", "YES"], largeText: largeText)
        let start = app.buttons["Start hike"].firstMatch
        if app.buttons["Show the nearest first"].exists { app.buttons["Show the nearest first"].tap() }
        allow(in: app, standingAt: Self.onTrail) { start.exists }
        reach(app.buttons.matching(identifier: "Start hike"), in: app).tap()
        if app.buttons["Allow and start"].waitForExistence(timeout: 4) { tap("Allow and start", in: app) }
        allow(in: app, standingAt: Self.onTrail) { face(app).exists }
        stand(at: Self.onTrail, untilFaceSays: "On the trail", in: app)
        XCTAssertFalse(app.staticTexts["lost-trail"].exists)
        // The first time its trail can't be opened. Later nobody knows but the hike itself.
        for i in 0..<2 {
            app = launch(largeText: largeText)
            let said = app.staticTexts.matching(
                NSPredicate(
                    format: "label BEGINSWITH 'The trails for your hike on ' AND label CONTAINS 'can’t lead you'")
            ).firstMatch
            XCTAssertTrue(said.waitForExistence(timeout: 20), "Start \(i): \(app.debugDescription)")
            picture("lost-trail-alert-\(i)\(end)")
            tap("OK", in: app)
            stand(at: Self.onTrail, untilFaceSays: "Hiking", in: app)
            openButtons(app)
            let stands = app.staticTexts["lost-trail"].firstMatch
            XCTAssertTrue(stands.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(stands.label.contains("may not warn you of closed parts"), stands.label)
            readAll(stands, in: app, picture: "lost-trail-buttons-\(i)\(end)")
        }
        app = launch()
        tap("OK", in: app)
        endAnyHike(app)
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
