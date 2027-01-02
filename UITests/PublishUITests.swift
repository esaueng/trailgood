import CryptoKit
import XCTest

/// Publishing a route of one's own, and using one of another hiker, with a folder in place of the service and a made-up sign-in.
@MainActor
final class PublishUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testPublishesARouteAndTakesItBack() throws {
        let (edition, hikers) = try world()
        let app = app(edition, hikers, opening: "Evening walk")
        app.launch()
        saveTheRoute("Evening walk", in: app)
        let own = figures(in: app)
        openPublishing(in: app)
        XCTAssertTrue(text("The name", in: app).label.contains("Evening walk"))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nothing else: '")).firstMatch.exists)
        XCTAssertEqual(hikers.asked.filter { $0 != "list" }, [])

        // Whoever closes Apple's sheet has sent nothing.
        try hikers.set("cancel", true)
        publish(in: app)
        tapApple(in: app)
        sleep(1)
        app.buttons["Not now"].tap()
        XCTAssertEqual(hikers.asked.filter { $0 != "list" }, [])
        try hikers.set("cancel", false)
        publish(in: app)
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        let sent = try XCTUnwrap(hikers.arrived().first)
        XCTAssertEqual(Set(sent.keys), ["id", "name", "length", "line"])
        XCTAssertEqual(sent["name"] as? String, "Evening walk")
        // The same on the page of the route, here, and for everybody else.
        let length = String(format: "%.1f mi", Double(try XCTUnwrap(sent["length"] as? Int)) / 1609.344)
        XCTAssertEqual(sent["length"] as? Int, Self.partLength)
        XCTAssertTrue(plain(text("The length", in: app).label).contains(length), text("The length", in: app).label)
        XCTAssertTrue(own.contains(length), own)

        // What became of it, after a restart too. The keychain still has the session.
        let id = try XCTUnwrap(sent["id"] as? String)
        try hikers.decide(id, "published")
        app.terminate()
        app.launchEnvironment["TRAILS_ROUTE"] = nil
        app.launch()
        openTheRoute("Evening walk", in: app)
        openPublishing(in: app)
        XCTAssertTrue(state("Published. Thank you", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(hikers.asked.contains("take-back"))
        app.buttons["Take it back"].tap()
        XCTAssertTrue(app.buttons["Publish"].waitForExistence(timeout: 10))
        XCTAssertEqual(try hikers.arrived().count, 0)

        // Signed in already, and this time it isn't used.
        publish(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        try hikers.decide(try XCTUnwrap(hikers.arrived().first?["id"] as? String), "refused name")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(publishLine(in: app).waitForExistence(timeout: 5))
        openPublishing(in: app)
        let why = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'We didn’t use it. Its name can’t be used'")
        ).firstMatch
        XCTAssertTrue(why.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Publish"].isEnabled)
    }

    func testWaitsForAConnectionAndSignsInAgain() throws {
        let (edition, hikers) = try world()
        let app = app(edition, hikers, opening: "Evening walk")
        app.launch()
        saveTheRoute("Evening walk", in: app)
        openPublishing(in: app)
        publish(in: app)
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))

        // Deleted here, it is taken back there, once that can be done.
        try hikers.set("offline", true)
        app.buttons["Take it back"].tap()
        XCTAssertTrue(state("Waiting for a connection", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(try hikers.arrived().count, 1)
        try hikers.set("offline", false)
        try hikers.set("out", true)
        app.buttons["Try now"].tap()
        XCTAssertTrue(state("Sign in again", in: app).waitForExistence(timeout: 10))
        app.buttons["Sign in"].tap()
        tapApple(in: app)
        XCTAssertTrue(app.buttons["Publish"].waitForExistence(timeout: 10))
        XCTAssertEqual(try hikers.arrived().count, 0)
    }

    func testSaysWhyARouteCannotBePublished() throws {
        let (edition, hikers) = try world(doubted: [
            "norway-ridge-pathway": "No record shows all of this land as public"
        ])
        let app = app(edition, hikers, opening: "Evening walk")
        app.launch()
        saveTheRoute("Evening walk", in: app)
        openPublishing(in: app)
        let why = app.staticTexts["cannot-publish"]
        XCTAssertTrue(why.waitForExistence(timeout: 20))
        XCTAssertTrue(why.label.contains("may be on private land"), why.label)
        XCTAssertFalse(app.buttons["Publish"].isEnabled)
    }

    func testFindsSavesAndReportsARouteOfAnotherHiker() throws {
        let (edition, hikers) = try world()
        // Not what the line has here. So whoever shows another number has it from somewhere else.
        try hikers.publish([("Ridge in the morning", Self.part)], length: 3100)
        try hikers.publish([("Somewhere else", Self.far)])
        // Nobody has signed this one.
        try hikers.publish([("Put there by somebody", Self.part)], badly: true)
        let app = app(edition, hikers)
        app.launch()
        openTheTrail(in: app)
        let found = hikerRoute("Ridge in the morning", in: app)
        XCTAssertTrue(found.waitForExistence(timeout: 20), "Asked for: \(hikers.asked)")
        scroll(to: found, in: app)
        XCTAssertTrue(plain(found.label).contains("From a hiker, 1.9 mi"), found.label)
        XCTAssertFalse(hikerRoute("Somewhere else", in: app).exists)
        XCTAssertFalse(hikerRoute("Put there by somebody", in: app).exists)
        found.tap()

        let from = app.descendants(matching: .any)["from-a-hiker"].firstMatch
        XCTAssertTrue(from.waitForExistence(timeout: 20))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Route from a hiker'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["Share"].exists)
        XCTAssertTrue(hasLength("1.9 mi", in: app))

        // A copy is the hiker's own.
        raiseTheSheet(in: app)
        let save = app.buttons["Save to your routes"]
        scroll(to: save, in: app)
        save.tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your route'")).firstMatch.waitForExistence(
                timeout: 10))

        // In Find too, with a word and without one.
        search(for: "morning", in: app)
        let line = app.buttons["Routes from hikers, 1"]
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        line.tap()
        let listed = hikerRoute("Ridge in the morning", in: app)
        XCTAssertTrue(listed.waitForExistence(timeout: 10))
        listed.tap()
        XCTAssertTrue(from.waitForExistence(timeout: 20))
        raiseTheSheet(in: app)
        let report = app.buttons["Report this route"]
        scroll(to: report, in: app)
        report.tap()
        XCTAssertTrue(app.buttons["It’s dangerous"].waitForExistence(timeout: 5))
        app.buttons["It’s dangerous"].tap()
        XCTAssertTrue(from.waitForNonExistence(timeout: 5))
        XCTAssertFalse(listed.exists)
        for _ in 0..<10 where !hikers.asked.contains(where: { $0.hasSuffix(" danger") }) { sleep(1) }
        XCTAssertTrue(hikers.asked.contains { $0.hasPrefix("report ") && $0.hasSuffix(" danger") })

        // It stays away.
        app.terminate()
        app.launch()
        openTheTrail(in: app)
        let sources = app.staticTexts["Sources"]
        scroll(to: sources, in: app)
        XCTAssertFalse(listed.exists)
    }

    /// As for every route, with what this iPhone knows today.
    func testChecksTheClosuresWhenOneIsOpened() throws {
        let (edition, hikers) = try world(closed: ["norway-ridge-pathway"])
        try hikers.publish([("Ridge in the morning", Self.part)])
        let app = app(edition, hikers)
        app.launch()
        openTheTrail(in: app)
        let found = hikerRoute("Ridge in the morning", in: app)
        // The list comes with the other trail files, a moment after the app opens.
        XCTAssertTrue(found.waitForExistence(timeout: 20), "Asked for: \(hikers.asked)")
        scroll(to: found, in: app)
        found.tap()
        XCTAssertTrue(app.descendants(matching: .any)["from-a-hiker"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Start hike"].exists)
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'closed'")).firstMatch.exists)
    }

    func testFollowsARouteOfAnotherHiker() throws {
        let (edition, hikers) = try world()
        try hikers.publish([("Ridge in the morning", Self.part)])
        let start = Self.part[0]
        place(start)
        let app = app(edition, hikers)
        allowWhatIsAsked()
        launchToHike(app)
        // Or the next test would open with this hike.
        addTeardownBlock { @MainActor in self.endAnyHike(in: app) }
        letItKnowWhere(app, at: start)
        openTheTrail(in: app)
        let found = hikerRoute("Ridge in the morning", in: app)
        // The list comes with the other trail files, a moment after the app opens.
        XCTAssertTrue(found.waitForExistence(timeout: 20), "Asked for: \(hikers.asked)")
        scroll(to: found, in: app)
        found.tap()
        XCTAssertTrue(app.buttons["Start hike"].firstMatch.waitForExistence(timeout: 20))
        let before = hikers.asked
        startHike(in: app, at: start)
        // The next turn is close, and then that is what it says.
        let status = app.staticTexts["status"]
        let isLed = { ["On your route", "Keep ", "Turn "].contains { status.label.hasPrefix($0) } }
        for second in 0..<40 where !status.exists || !isLed() {
            place((start.latitude + (second.isMultiple(of: 2) ? 0.00002 : 0), start.longitude))
            sleep(1)
        }
        XCTAssertTrue(isLed(), status.label)
        XCTAssertEqual(hikers.asked, before)
    }

    func testDeletesTheAccount() throws {
        let (edition, hikers) = try world()
        let app = app(edition, hikers, opening: "Evening walk")
        app.launch()
        saveTheRoute("Evening walk", in: app)
        openPublishing(in: app)
        publish(in: app)
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        try hikers.set("apple-is-away", true)
        openTheAccount(in: app)
        XCTAssertTrue(app.buttons["Evening walk, Waiting"].waitForExistence(timeout: 5))
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete your account'")).firstMatch
        scroll(to: delete, in: app)
        try hikers.set("full", true)
        delete.tap()
        tapApple(in: app)
        // The service didn't answer. Nobody knows, so nothing says that it is deleted, or that it isn't.
        let unfinished = app.staticTexts["account-unfinished"]
        XCTAssertTrue(unfinished.waitForExistence(timeout: 10))
        let result = app.staticTexts["account-result"]
        XCTAssertFalse(result.exists)
        XCTAssertTrue(app.buttons["Evening walk, Not known"].exists)
        try hikers.set("full", false)
        scroll(to: delete, in: app)
        delete.tap()
        tapApple(in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertTrue(result.label.contains("couldn’t tell Apple"), result.label)
        XCTAssertFalse(unfinished.exists)
        XCTAssertFalse(app.buttons["Evening walk, Waiting"].exists || app.buttons["Evening walk, Not known"].exists)
        XCTAssertEqual(try hikers.arrived().count, 0)
    }

    /// It isn't gone, and only the account that it was published with can take it back.
    func testARouteOfAnotherAppleAccount() throws {
        let (edition, hikers) = try world()
        let app = app(edition, hikers, opening: "Evening walk")
        app.launch()
        saveTheRoute("Evening walk", in: app)
        openPublishing(in: app)
        publish(in: app)
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        try hikers.set("out", true)
        openTheAccount(in: app)
        let again = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign in'")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        try hikers.signsIn(as: "another")
        scroll(to: again, in: app)
        again.tap()
        tapApple(in: app)
        let row = app.buttons["Evening walk, Not known"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertFalse(again.exists)
        bringUp(row, in: app)
        row.tap()
        XCTAssertTrue(state("Not known whether it’s there", in: app).waitForExistence(timeout: 10))
        keepPicture(of: app, "18 Published with another Apple Account, light, L")
        app.buttons["Take it back"].tap()
        XCTAssertTrue(state("Waiting for another account", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(try hikers.arrived().count, 1)
        XCTAssertFalse(hikers.asked.contains("take-back"))
        keepPicture(of: app, "19 Waiting for another Apple Account, light, L")

        // The other page says it too.
        openTheAccount(in: app)
        let other = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign in with another account'"))
            .firstMatch
        scroll(to: other, in: app)
        keepPicture(of: app, "20 Account with a route of another one, light, L")
        try hikers.signsIn(as: "hiker")
        other.tap()
        tapApple(in: app)
        XCTAssertTrue(other.waitForNonExistence(timeout: 10))
        XCTAssertEqual(try hikers.arrived().count, 0)
        XCTAssertFalse(app.buttons["Evening walk, Taking it back"].exists)
    }

    /// Published before TrailGood kept with which Apple Account. Signing in with the right one says how it stands.
    func testARouteFromBeforeTheAccountWasKept() throws {
        let (edition, hikers) = try world()
        let app = app(edition, hikers, opening: "Evening walk")
        app.launch()
        saveTheRoute("Evening walk", in: app)
        openPublishing(in: app)
        publish(in: app)
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        app.terminate()
        try hikers.forgetWhoseTheyAre()
        try hikers.set("out", true)
        app.launchEnvironment["TRAILS_ROUTE"] = nil
        app.launch()
        openTheRoute("Evening walk", in: app)
        openPublishing(in: app)
        XCTAssertTrue(state("Not known whether it’s there", in: app).waitForExistence(timeout: 10))
        let signIn = app.buttons["Sign in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Take it back"].exists)
        keepPicture(of: app, "21 Published before the account was kept, light, L")

        // With another one it stays like that.
        try hikers.signsIn(as: "another")
        signIn.tap()
        tapApple(in: app)
        let again = app.buttons["Sign in with another account"]
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertTrue(state("Not known whether it’s there", in: app).exists)
        try hikers.signsIn(as: "hiker")
        again.tap()
        XCTAssertTrue(app.buttons["apple"].firstMatch.waitForExistence(timeout: 10))
        keepPicture(of: app, "22 Sign in with the account that has it, light, L")
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(try hikers.arrived().count, 1)
        XCTAssertFalse(hikers.asked.contains("take-back"))
    }

    /// Whoever asks for the account to be deleted doesn't want to publish what still waits, also when that doesn't work.
    func testWhatStillWaitedIsNotPublishedAfterADeletion() throws {
        let (edition, hikers) = try world()
        let app = app(edition, hikers, opening: "Evening walk")
        app.launchEnvironment["ROUTES_PAUSE"] = "2"
        app.launch()
        saveTheRoute("Evening walk", in: app)
        openPublishing(in: app)
        publish(in: app)
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        app.buttons["Take it back"].tap()
        XCTAssertTrue(app.buttons["Publish"].waitForExistence(timeout: 10))
        try hikers.set("offline", true)
        publish(in: app)
        XCTAssertTrue(state("Waiting for a connection", in: app).waitForExistence(timeout: 10))

        openTheAccount(in: app)
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete your account'")).firstMatch
        scroll(to: delete, in: app)
        delete.tap()
        tapApple(in: app)
        XCTAssertTrue(app.staticTexts["account-result"].waitForExistence(timeout: 10))
        let row = app.buttons["Evening walk, Not published"]
        XCTAssertTrue(row.exists)
        let count = hikers.asked.count { $0 == "publish" }
        try hikers.set("offline", false)
        // Longer than until the next tries.
        sleep(6)
        XCTAssertEqual(hikers.asked.count { $0 == "publish" }, count)
        XCTAssertEqual(try hikers.arrived().count, 0)

        bringUp(row, in: app)
        row.tap()
        let why = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'It isn’t published.'")).firstMatch
        XCTAssertTrue(why.waitForExistence(timeout: 10))
        keepPicture(of: app, "17 Not published, light, L")
        // Only when the hiker wants it, and under another ID than the one that was taken back.
        publish(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(try hikers.arrived().count, 1)
    }

    /// A hike with photos becomes a route that is published. Each goes its own way, and the pages and questions say so.
    func testPublishesTheRouteOfAHikeWithPhotos() throws {
        let edition = try editionWithAHike()
        let hikers = try TestHikers(next: edition)
        let app = edition.app()
        hikers.use(in: app)
        try use(photos: [(0.2, ""), (0.5, "")], in: app)
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(2, of: 2, in: app).waitForExistence(timeout: 30))
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save as a route'")).firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        reveal(save, in: app)
        XCTAssertTrue(save.label.contains("unless you publish it"), save.label)
        keepPicture(of: app, "18 A hike with photos, to save as a route")
        save.tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open your route'")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        openPublishing(in: app)
        publish(in: app)
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        // Nothing of the hike, and nothing of its photos.
        XCTAssertEqual(Set(try XCTUnwrap(hikers.arrived().first).keys), ["id", "name", "length", "line"])

        openTheData(in: app)
        XCTAssertTrue(text("Photos, ", in: app).waitForExistence(timeout: 10))
        keepPicture(of: app, "19 Your data, its top")
        let routes = app.buttons["Published routes, 1"]
        bringUp(routes, in: app)
        XCTAssertTrue(said("What you published stays on our server", in: app).exists)
        keepPicture(of: app, "20 Your data, its end")
        let delete = app.buttons["Delete all hikes"]
        scroll(to: delete, in: app)
        delete.tap()
        XCTAssertTrue(said("The 2 photos in them are deleted too", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(said("Your routes stay", in: app).exists)
        keepPicture(of: app, "21 Delete all hikes")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["data-result"].waitForExistence(timeout: 15))
        XCTAssertEqual(try files(of: edition), [])
        // The route is its own.
        XCTAssertTrue(routes.exists)
        XCTAssertEqual(try hikers.arrived().count, 1)
        XCTAssertFalse(hikers.asked.contains("take-back"))
    }

    /// As it is for everybody who publishes nothing: the same list for all, once a day, and nobody is asked to sign in.
    func testOnlyGetsTheListUntilSomebodyPublishes() throws {
        let (edition, hikers) = try world()
        try hikers.publish([("Ridge in the morning", Self.part)])
        let app = app(edition, hikers, opening: "Evening walk")
        app.launch()
        saveTheRoute("Evening walk", in: app)
        raiseTheSheet(in: app)
        bringUp(publishLine(in: app), in: app)
        openTheTrail(in: app)
        scroll(to: app.staticTexts["Routes from hikers"], in: app)
        openTheData(in: app)
        XCTAssertTrue(said("an account only if you publish a route", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(hikers.asked, ["list"])
        app.terminate()
        app.launchEnvironment["TRAILS_ROUTE"] = nil
        app.launch()
        openTheRoute("Evening walk", in: app)
        sleep(2)
        XCTAssertEqual(hikers.asked, ["list"])
    }
}

@MainActor
extension AccessibilityUITests {
    // MARK: Pictures, and Apple's own checks

    func testScreensOfPublishing() throws { try lookAtAll("L", "light") }
    func testScreensOfPublishingInDarkColors() throws { try lookAtAll("L", "dark") }
    func testScreensOfPublishingWithTheLargestText() throws { try lookAtAll("AccessibilityXXXL", "light") }

    private func lookAtAll(_ textSize: String, _ colors: String) throws {
        let (edition, hikers) = try world()
        // Like the hiker's own one in these pictures, so it has to look as long.
        try hikers.publish([("Ridge in the morning", Self.part)], length: Self.partLength)
        try hikers.publish([
            ("Around the whole ridge", Self.loop), ("Somewhere else", Self.far),
        ])
        let app = app(edition, hikers, opening: "Evening walk")
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
        ]
        func look(_ screen: String, isSheet: Bool = false) throws {
            sleep(1)
            keepPicture(of: app, "\(screen), \(colors), \(textSize)")
            try audit(app, "\(screen), \(colors), \(textSize)", isSheet: isSheet)
        }
        app.launch()
        saveTheRoute("Evening walk", in: app)
        raiseTheSheet(in: app)
        bringUp(publishLine(in: app), in: app)
        try look("1 Your route")
        bringUp(publishLine(in: app), in: app)
        publishLine(in: app).tap()
        XCTAssertTrue(app.staticTexts["Publish this route"].waitForExistence(timeout: 5))
        XCTAssertTrue(text("The name", in: app).waitForExistence(timeout: 20))
        sleep(2)
        try look("2 Publish")
        raiseTheSheet(in: app)
        try look("3 Publish, all of it")
        bringUp(app.buttons["Publish"], in: app)
        keepPicture(of: app, "3 Publish, its end, \(colors), \(textSize)")
        app.buttons["Publish"].tap()
        XCTAssertTrue(app.buttons["apple"].firstMatch.waitForExistence(timeout: 5))
        try look("4 Sign in", isSheet: true)
        bringUp(app.buttons["apple"].firstMatch, in: app)
        tapApple(in: app)
        XCTAssertTrue(state("Waiting for a person", in: app).waitForExistence(timeout: 10))
        try look("5 Waiting")
        let id = try XCTUnwrap(hikers.arrived().first?["id"] as? String)
        try hikers.decide(id, "published")
        app.buttons["Close"].firstMatch.tap()
        bringUp(publishLine(in: app), in: app)
        publishLine(in: app).tap()
        XCTAssertTrue(state("Published. Thank you", in: app).waitForExistence(timeout: 10))
        try look("6 Published")
        try hikers.decide(id, "refused private")
        app.buttons["Close"].firstMatch.tap()
        bringUp(publishLine(in: app), in: app)
        publishLine(in: app).tap()
        let why = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'We didn’t use it. A part of it may be'")
        ).firstMatch
        XCTAssertTrue(why.waitForExistence(timeout: 10))
        try look("7 Not used")

        openTheAccount(in: app)
        try look("8 Published routes")
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete your account'")).firstMatch
        bringUp(delete, in: app)
        delete.tap()
        try look("9 Delete the account", isSheet: true)
        bringUp(app.buttons["Not now"], in: app)
        app.buttons["Not now"].tap()

        closePages(in: app)
        openTheTrail(in: app)
        let found = hikerRoute("Ridge in the morning", in: app)
        XCTAssertTrue(found.waitForExistence(timeout: 20))
        bringUp(found, in: app)
        try look("10 On the page of a trail")
        bringUp(found, in: app)
        found.tap()
        XCTAssertTrue(app.descendants(matching: .any)["from-a-hiker"].firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        try look("11 Route of a hiker")
        raiseTheSheet(in: app)
        let report = app.buttons["Report this route"]
        bringUp(report, in: app)
        try look("12 Route of a hiker, its end")
        bringUp(report, in: app)
        report.tap()
        XCTAssertTrue(app.buttons["It’s dangerous"].waitForExistence(timeout: 5))
        try look("13 Report", isSheet: true)
        bringUp(app.buttons["Don’t report it"], in: app)
        app.buttons["Don’t report it"].tap()
        showTheList(in: app)
        // The name of the trail is still there, and no route has it.
        bringUp(app.buttons["Clear"].firstMatch, in: app)
        app.buttons["Clear"].firstMatch.tap()
        // The field has the keyboard again.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let all = app.buttons["Routes from hikers"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        bringUp(all, in: app)
        try look("14 Find")
        bringUp(all, in: app)
        all.tap()
        XCTAssertTrue(hikerRoute("Ridge in the morning", in: app).waitForExistence(timeout: 10))
        try look("15 Routes from hikers")

        closePages(in: app)
        try hikers.set("full", true)
        openTheAccount(in: app)
        bringUp(delete, in: app)
        delete.tap()
        bringUp(app.buttons["apple"].firstMatch, in: app)
        tapApple(in: app)
        let unfinished = app.staticTexts["account-unfinished"]
        XCTAssertTrue(unfinished.waitForExistence(timeout: 10))
        bringUp(unfinished, in: app)
        try look("16 The account, not known")
    }
}

@MainActor
extension XCTestCase {
    // MARK: Steps

    /// A walk on Norway Ridge, from the parking.
    fileprivate static var part: [Place] { Array(loop.prefix(24)) }
    /// m. So long the app says it is, along the trail.
    fileprivate static var partLength: Int { 2022 }
    /// A line that is on no trail there. The app would say so, and it is nowhere near the others.
    fileprivate static var far: [Place] { loop.prefix(24).map { ($0.latitude + 0.6, $0.longitude) } }

    fileprivate func world(doubted: [String: String] = [:], closed: Set<String> = []) throws -> (
        TestEdition, TestHikers
    ) {
        let edition = try TestEdition(doubted: doubted, closedSince: closed)
        addTeardownBlock { @MainActor in edition.remove() }
        return (edition, try TestHikers(next: edition))
    }

    fileprivate func app(_ edition: TestEdition, _ hikers: TestHikers, opening route: String? = nil) -> XCUIApplication
    {
        let app = edition.app()
        hikers.use(in: app)
        if let route {
            let points = Self.part.map { "<trkpt lat=\"\($0.latitude)\" lon=\"\($0.longitude)\"/>" }.joined()
            let gpx = """
                <gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><name>\(route)</name>\
                <trkseg>\(points)</trkseg></trk></gpx>
                """
            let file = edition.folder.appending(path: "route.gpx")
            try? gpx.write(to: file, atomically: true, encoding: .utf8)
            app.launchEnvironment["TRAILS_ROUTE"] = file.path
        }
        return app
    }

    fileprivate func saveTheRoute(_ name: String, in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts[name].waitForTheTrails())
        app.buttons["Save route"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 10))
        sleep(1)
    }

    fileprivate func openTheRoute(_ name: String, in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["tab-plan"].firstMatch.waitForTheTrails())
        go(to: "plan", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(row.waitForTheTrails())
        row.tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 10))
        sleep(1)
    }

    fileprivate func publishLine(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Publish this route'")).firstMatch
    }

    fileprivate func openPublishing(in app: XCUIApplication) {
        raiseTheSheet(in: app)
        scroll(to: publishLine(in: app), in: app)
        publishLine(in: app).tap()
        XCTAssertTrue(text("You can take it back", in: app).waitForExistence(timeout: 10))
        sleep(1)
    }

    fileprivate func publish(in app: XCUIApplication) {
        let button = app.buttons["Publish"]
        XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        button.tap()
        sleep(1)
    }

    fileprivate func tapApple(in app: XCUIApplication) {
        let apple = app.buttons["apple"].firstMatch
        XCTAssertTrue(apple.waitForExistence(timeout: 10))
        apple.tap()
    }

    fileprivate func openTheTrail(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForTheTrails() || app.buttons["Close"].firstMatch.exists)
        open("Norway Ridge Pathway", in: app)
        raiseTheSheet(in: app)
    }

    fileprivate func openTheData(in app: XCUIApplication) {
        go(to: "hikes", in: app)
        app.buttons["Settings"].firstMatch.tap()
        let data = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your data'")).firstMatch
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5))
        bringUp(data, in: app)
        data.tap()
        XCTAssertTrue(app.staticTexts["Your data"].waitForExistence(timeout: 5))
        sleep(1)
    }

    fileprivate func openTheAccount(in app: XCUIApplication) {
        openTheData(in: app)
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Published routes'")).firstMatch
        bringUp(account, in: app)
        account.tap()
        XCTAssertTrue(app.staticTexts["Your account"].waitForExistence(timeout: 5))
        sleep(1)
    }

    fileprivate func state(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'publishing-state' AND label == %@", title))
            .firstMatch
    }

    /// The numbers at the top of the page of a route.
    fileprivate func figures(in app: XCUIApplication) -> String {
        let figures = app.descendants(matching: .any)["route-figures"].firstMatch
        XCTAssertTrue(figures.waitForExistence(timeout: 10))
        return plain(figures.descendants(matching: .any).allElementsBoundByIndex.map(\.label).joined(separator: ", "))
    }
    /// A number and its unit stay on one line, so the space between them isn't a usual one.
    fileprivate func plain(_ text: String) -> String {
        text.replacing("\u{A0}", with: " ").replacing("\u{202F}", with: " ")
    }
    fileprivate func hasLength(_ length: String, in app: XCUIApplication) -> Bool { figures(in: app).contains(length) }

    /// A line of a list, by how it begins.
    fileprivate func text(_ start: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    fileprivate func hikerRoute(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS 'From a hiker'", name))
            .firstMatch
    }
}

/// The folder that is there in place of the service. `TestRouteBox` in the app is the other side.
@MainActor
struct TestHikers {
    private let folder: URL
    private let own: URL
    private let phone: URL
    private let key = Curve25519.Signing.PrivateKey()

    init(next edition: TestEdition) throws {
        let test = edition.folder.deletingLastPathComponent()
        folder = test.appending(path: "Routes", directoryHint: .isDirectory)
        own = test.appending(path: "OwnRoutes", directoryHint: .isDirectory)
        phone = test.appending(path: "RoutesOnPhone", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try publish([])
    }

    func use(in app: XCUIApplication) {
        app.launchEnvironment["ROUTES_TO"] = folder.path
        app.launchEnvironment["ROUTES_ROOT"] = own.path
        app.launchEnvironment["ROUTES_KEY"] = key.publicKey.rawRepresentation.base64EncodedString()
    }

    func set(_ mark: String, _ isOn: Bool) throws {
        let mark = folder.appending(path: mark)
        if isOn { try Data().write(to: mark) } else { try? FileManager.default.removeItem(at: mark) }
    }

    /// The Apple Account of the iPhone from now on. It is "hiker" before that.
    func signsIn(as user: String) throws { try Data(user.utf8).write(to: folder.appending(path: "user")) }

    /// What the app knew before it kept with which account a route was published.
    func forgetWhoseTheyAre() throws {
        let file = phone.appending(path: "mine.json")
        var all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let entries = try XCTUnwrap(all["entries"] as? [[String: Any]])
        XCTAssertTrue(entries.allSatisfy { $0["account"] != nil })
        all["entries"] = entries.map { $0.filter { $0.key != "account" } }
        try JSONSerialization.data(withJSONObject: all).write(to: file)
    }

    /// What the app has asked for.
    var asked: [String] {
        ((try? String(contentsOf: folder.appending(path: "asked.txt"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    func arrived() throws -> [[String: Any]] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != "list.json" }
            .compactMap { try JSONSerialization.jsonObject(with: Data(contentsOf: $0)) as? [String: Any] }
    }

    func decide(_ id: String, _ state: String) throws {
        try Data(state.utf8).write(to: folder.appending(path: "\(id).state"))
    }

    /// Puts routes on the list that every iPhone gets, next to those that are there.
    ///
    /// - Parameter length: m, along the trails. Of the line alone when there is none.
    func publish(_ routes: [(name: String, places: [XCTestCase.Place])], length: Int? = nil, badly: Bool = false) throws
    {
        let file = folder.appending(path: "list.json")
        let old = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])?["routes"]
        let new = try routes.map { name, places -> [String: Any] in
            let id = UUID().uuidString.replacing("-", with: "").lowercased()
            let length =
                length
                ?? Int(
                    zip(places, places.dropFirst()).reduce(0) { sum, pair in
                        sum
                            + hypot(
                                (pair.1.latitude - pair.0.latitude) * 111_195,
                                (pair.1.longitude - pair.0.longitude) * 78_600)
                    })
            let line = Self.encode(places)
            // share/README.md, "The signature".
            let message = Data("TrailGood route 1\ntest\n\(id)\n\(length)\n\(line)\n\(name)".utf8)
            let signature = try (badly ? Curve25519.Signing.PrivateKey() : key).signature(for: message)
            return [
                "id": id, "name": name, "length": length, "line": line, "key": "test",
                "ed25519": signature.base64EncodedString(),
            ]
        }
        let all = (old as? [Any] ?? []) + new
        try JSONSerialization.data(withJSONObject: ["format": 1, "mark": "test", "routes": all]).write(to: file)
    }

    /// An encoded polyline.
    private static func encode(_ places: [XCTestCase.Place]) -> String {
        var (text, before) = ("", (0, 0))
        for place in places {
            let now = (Int((place.latitude * 1e5).rounded()), Int((place.longitude * 1e5).rounded()))
            for step in [now.0 - before.0, now.1 - before.1] {
                var left = step < 0 ? ~(step << 1) : step << 1
                while left >= 32 {
                    text.unicodeScalars.append(Unicode.Scalar(UInt8((32 | left & 31) + 63)))
                    left >>= 5
                }
                text.unicodeScalars.append(Unicode.Scalar(UInt8(left + 63)))
            }
            before = now
        }
        return text
    }
}
