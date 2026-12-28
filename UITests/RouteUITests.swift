import XCTest

/// Routes of the hiker's own: draw one on the map and from the list, save it, hike it, change it, and delete it.
@MainActor
final class RouteUITests: XCTestCase {
    private let route = "Evening walk"

    override func setUp() async throws { continueAfterFailure = false }

    func testDrawsSavesAndFollowsARoute() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        startClean(in: app)
        letItKnowWhere(app, at: Self.onTrail)
        // Here the map opens at the nearest trail, close enough to tap one.
        startDrawing(in: app)
        let hint = app.staticTexts["hint"]
        XCTAssertTrue(hint.waitForTheTrails())
        XCTAssertTrue(hint.label.hasPrefix("Tap a trail to start"), hint.label)
        XCTAssertFalse(app.buttons["Save route"].exists)

        // Down the middle of the map there is a trail to tap somewhere, for the start and for where to go.
        tapTheTrail(in: app, along: 0.5) { hint.exists && hint.label.hasPrefix("Now tap where to go") }
        XCTAssertFalse(app.buttons["Save route"].isEnabled)
        tapTheTrail(in: app, along: 0.45) { app.buttons["Save route"].isEnabled }
        goBackToTheStart(in: app)
        XCTAssertTrue(shape("there and back", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Back to start"].isEnabled)
        app.buttons["Undo"].tap()
        XCTAssertTrue(shape("one way", in: app).waitForExistence(timeout: 5))
        goBackToTheStart(in: app)
        XCTAssertTrue(shape("there and back", in: app).waitForExistence(timeout: 5))

        // Nothing drawn is lost by accident.
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Leave without saving?"].waitForExistence(timeout: 5))
        app.buttons["Keep drawing"].tap()
        XCTAssertTrue(app.buttons["Keep drawing"].waitForNonExistence(timeout: 5))
        save(as: route, suggested: "Cedar Run Nature Trail, there and back", in: app)

        // Saved, it is found again after the app was closed, by the search.
        XCTAssertTrue(app.staticTexts[route].waitForExistence(timeout: 5))
        app.terminate()
        launchToHike(app)
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        search(for: "evening", in: app)
        let found = button(route, in: app)
        XCTAssertTrue(found.waitForTheTrails())
        XCTAssertTrue(found.label.contains("There and back"), found.label)
        found.tap()

        startHike(in: app)
        // Where it was tapped on the map can be further along the trail than the first few steps.
        let onIt = ["On the trail", "Off your route"]
        stand(at: Self.onTrail, until: "On your route", or: onIt, in: app)
        walk(Array(Self.trail.dropLast(4)))
        XCTAssertTrue((onIt + ["On your route"]).contains(app.staticTexts["status"].label))
        // Killed on the way, the app goes on with the same route.
        app.terminate()
        launchToHike(app)
        stand(at: Self.trail[7], until: "On your route", or: onIt, in: app)
        walk(Array(Self.trail[7...]))
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        // The hike has the name of the route, and stays when that is deleted.
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
        XCTAssertTrue(button(route, in: app).waitForExistence(timeout: 5))
        go(to: "plan", in: app)
        XCTAssertTrue(button(route, in: app).waitForTheTrails())
        deleteRoutes(in: app)
        go(to: "hikes", in: app)
        let hike = button(route, in: app)
        XCTAssertTrue(hike.waitForExistence(timeout: 5))
        hike.tap()
        app.buttons["Delete this hike"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Hikes"].waitForExistence(timeout: 5))
    }

    /// A route tells how far it still is, about when it is done, and when it ends. Here from the parking to the end of
    /// the trail, but walked the other way.
    func testTellsHowFarTheRouteStillIs() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        launchToHike(app)
        startClean(in: app)
        startDrawing(on: "Cedar Run Nature Trail", in: app)
        let list = list(in: app)
        list.buttons.firstMatch.tap()
        let north = list.buttons.matching(NSPredicate(format: "label BEGINSWITH 'North,'")).firstMatch
        for _ in 0..<2 {
            XCTAssertTrue(north.waitForExistence(timeout: 5))
            north.tap()
            sleep(1)
        }
        XCTAssertTrue(list.buttons.firstMatch.label.hasPrefix("South,"), "Not at the end of the trail")
        save(as: route, suggested: "Cedar Run Nature Trail, one way", in: app)

        XCTAssertTrue(app.staticTexts[route].waitForExistence(timeout: 5))
        sleep(1)
        startHike(in: app)
        stand(at: Self.onTrail, until: "On your route", in: app)
        walk(Array(Self.trail.dropLast(3)))
        let line = app.staticTexts["status-line"]
        XCTAssertEqual(app.staticTexts["status"].label, "On your route")
        XCTAssertTrue(line.label.hasSuffix("along it."), line.label)
        // Not "on level ground": the heights along this trail are known.
        for name in ["left", "finish, about"] {
            let shown = figure(name, in: app)
            XCTAssertTrue(shown.exists, name)
            XCTAssertFalse(shown.label.contains("Not known"), shown.label)
        }

        // That is a dash until the hiker has walked for a while.
        XCTAssertTrue(figure("your pace, a mile", in: app).exists)
        sheet(in: app).tap()
        let toGo = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'min to go'")).firstMatch
        XCTAssertTrue(toGo.waitForExistence(timeout: 5))

        // After the app was killed it is as far along as before.
        let left = figure("left", in: app).label
        app.terminate()
        launchToHike(app)
        stand(at: Self.trail[8], until: "On your route", in: app)
        XCTAssertEqual(figure("left", in: app).label, left)

        // Whatever else is said about it.
        let finish = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'finish, about'")).firstMatch
        XCTAssertTrue(finish.exists)

        // No guess where it would be wrong: off the trail, during a break, and on the way back.
        stand(at: Self.offTrail, until: "Off the trail", in: app)
        XCTAssertFalse(finish.exists)
        XCTAssertTrue(figure("hiked", in: app).exists)
        stand(at: Self.trail[8], until: "On your route", in: app)
        app.buttons["Way back"].tap()
        XCTAssertTrue(app.buttons["Keep hiking"].waitForExistence(timeout: 5))
        XCTAssertFalse(finish.exists)
        app.buttons["Keep hiking"].tap()
        app.buttons["Pause"].tap()
        stand(at: Self.trail[8], until: "Paused", in: app)
        XCTAssertFalse(finish.exists)
        app.buttons["Keep hiking"].tap()
        stand(at: Self.trail[8], until: "On your route", in: app)
        walk(Array(Self.trail[8...]))
        stand(at: Self.trail[11], until: "End of your route", in: app)
        XCTAssertTrue(app.buttons["Walk on"].exists)
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        deleteRoutes(in: app)
    }

    func testSaysThatThereAreNoRoutesOnlyOnceTheyAreRead() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        allowWhatIsAsked()
        app.launch()
        startClean(in: app)
        app.terminate()
        app.launchArguments = ["-routesWait", "60"]
        app.launch()

        let isWaiting = app.activityIndicators.firstMatch
        let noRoutes = app.staticTexts.matching(NSPredicate(format: "label == 'A route you save shows up here.'"))
            .firstMatch
        XCTAssertTrue(app.buttons["tab-plan"].firstMatch.waitForExistence(timeout: 20))
        go(to: "plan", in: app)
        XCTAssertTrue(app.staticTexts["Your routes"].waitForExistence(timeout: 10))
        XCTAssertTrue(isWaiting.exists)
        XCTAssertFalse(noRoutes.exists)

        let nothing = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No trail by that name'"))
            .firstMatch
        XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForExistence(timeout: 20))
        search(for: "evening", in: app)
        XCTAssertTrue(isWaiting.waitForExistence(timeout: 5))
        XCTAssertFalse(nothing.exists)

        // The minute, and then the trails have to be joined.
        XCTAssertTrue(nothing.waitForExistence(timeout: 120))
        XCTAssertFalse(isWaiting.exists)
        // The keyboard is over the bar.
        app.typeText("\n")
        go(to: "plan", in: app)
        XCTAssertTrue(noRoutes.waitForExistence(timeout: 5))
    }

    /// The same without the map, for someone who can't see it. Then renamed, shared, changed and deleted.
    func testDrawsARouteFromTheList() throws {
        // The map opens there, far from the trail that is chosen then.
        place(Self.onTrail)
        let app = try appWithTrails()
        app.launch()
        startClean(in: app)
        startDrawing(on: "Norway Ridge Pathway", in: app)
        let list = list(in: app)
        // Another one can be chosen until something is drawn.
        list.buttons["Another trail"].tap()
        choose("Norway Ridge Pathway", in: app)
        list.buttons.firstMatch.tap()
        XCTAssertTrue(question("Where to?", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save route"].isEnabled)
        for step in 1...2 {
            list.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["Save route"].wait(for: \.isEnabled, toEqual: true, timeout: 5), "step \(step)")
        }
        app.buttons["Start over"].tap()
        XCTAssertTrue(app.buttons["Save route"].waitForNonExistence(timeout: 5))
        list.buttons.firstMatch.tap()
        XCTAssertTrue(question("Where to?", in: app).waitForExistence(timeout: 5))
        list.buttons.firstMatch.tap()
        save(as: route, suggested: "Norway Ridge Pathway, one way", in: app)

        // One tap, as nothing in the file is about the hiker.
        app.buttons["Share"].tap()
        XCTAssertTrue(shareSheet(in: app).waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Share the file"].exists)
        closeTheShareSheet(in: app)
        rename("Morning walk", in: app)

        // With a star it is among the favorites, and not in both lists.
        let star = app.buttons["Favorite"]
        star.tap()
        XCTAssertTrue(star.wait(for: \.isSelected, toEqual: true, timeout: 5))
        go(to: "plan", in: app)
        let row = button("Morning walk", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Morning walk'")).count, 1)
        XCTAssertFalse(app.staticTexts["Your routes"].exists)
        keepPicture(of: app, "A route with a star")
        row.tap()
        XCTAssertTrue(star.wait(for: \.isSelected, toEqual: true, timeout: 5))
        star.tap()
        XCTAssertTrue(star.wait(for: \.isSelected, toEqual: false, timeout: 5))

        // Changed, it keeps the name the hiker gave it, and its place among the routes.
        let change = app.buttons["Change the route"]
        scroll(to: change, in: app)
        change.tap()
        XCTAssertTrue(app.buttons["Undo"].waitForTheTrails())
        XCTAssertFalse(app.buttons["Save route"].isEnabled)
        goBackToTheStart(in: app)
        XCTAssertTrue(shape("there and back", in: app).waitForExistence(timeout: 5))
        app.buttons["Save route"].tap()
        XCTAssertTrue(app.buttons["Undo"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Morning walk"].waitForExistence(timeout: 5))
        XCTAssertTrue(shape("there and back", in: app).exists)
        deleteRoutes(in: app)
    }

    /// Where the trails are the closest together: every tap changes the numbers at once, and the map stays under the finger.
    func testATapAnswersAtOnce() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        app.launch()
        startClean(in: app)
        letItKnowWhere(app, at: Self.onTrail)
        startDrawing(in: app)
        XCTAssertTrue(app.staticTexts["hint"].waitForTheTrails())
        tapTheTrail(in: app, along: 0.5) { app.buttons["Undo"].exists }
        let undo = app.buttons["Undo"]
        for _ in 0..<3 {
            tapTheTrail(in: app, along: 0.45) { app.buttons["Save route"].isEnabled }
            let began = Date.now
            undo.tap()
            XCTAssertTrue(app.staticTexts["hint"].waitForExistence(timeout: 5))
            // Most of it is the test itself, which waits until the app is idle.
            XCTAssertLessThan(Date.now.timeIntervalSince(began), 4)
        }
        // Without anything drawn nobody is asked.
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Your routes"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Leave without saving?"].exists)
    }

    /// A friend's file asks before it takes the place of what is drawn.
    func testAFileDoesNotTakeWhatIsDrawn() throws {
        place(Self.onTrail)
        let app = try appWithTrails()
        app.launch()
        startClean(in: app)
        startDrawing(on: "Norway Ridge Pathway", in: app)
        let list = list(in: app)
        list.buttons.firstMatch.tap()
        XCTAssertTrue(question("Where to?", in: app).waitForExistence(timeout: 5))
        list.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Save route"].wait(for: \.isEnabled, toEqual: true, timeout: 5))

        let file = try friendsRoute()
        XCUIDevice.shared.system.open(file)
        XCTAssertTrue(app.staticTexts["Leave without saving?"].waitForExistence(timeout: 10))
        app.buttons["Keep drawing"].tap()
        XCTAssertTrue(app.buttons["Keep drawing"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save route"].isEnabled)
        XCUIDevice.shared.system.open(file)
        XCTAssertTrue(app.buttons["Leave"].waitForExistence(timeout: 10))
        app.buttons["Leave"].tap()
        XCTAssertTrue(app.staticTexts["From a friend"].waitForTheTrails())
        XCTAssertFalse(app.buttons["Undo"].exists)
    }

    /// A trail with a star, but whose map isn't here.
    func testOffersTheMapOfAFavorite() throws {
        let app = try appWithTrails()
        app.launch()
        endAnyHike(in: app)
        open("Shingle Mill Pathway", in: app)
        app.buttons["Favorite"].tap()
        closePages(in: app)
        go(to: "plan", in: app)
        let offer = app.staticTexts["One favorite has no map yet. Get it while you have a signal."]
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["missing-map"].firstMatch.exists)

        open("Shingle Mill Pathway", in: app)
        app.buttons["Favorite"].tap()
        closePages(in: app)
        go(to: "plan", in: app)
        XCTAssertTrue(app.staticTexts["Favorites"].waitForExistence(timeout: 5))
        XCTAssertFalse(offer.exists)
    }

    /// A trail goes as a link, and such a link opens its page, whatever is open.
    func testSharesATrailAndOpensItsLink() throws {
        let app = try appWithTrails()
        app.launch()
        endAnyHike(in: app)
        open("Norway Ridge Pathway", in: app)
        app.buttons["Share"].tap()
        XCTAssertTrue(shareSheet(in: app).waitForExistence(timeout: 15))
        sleep(2)
        keepPicture(of: app, "Share a trail")
        closeTheShareSheet(in: app)

        app.open(try XCTUnwrap(URL(string: "https://trailgood.app/trail#cedar-run-nature-trail")))
        XCTAssertTrue(app.staticTexts["Cedar Run Nature Trail"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Favorite"].exists)
        app.open(try XCTUnwrap(URL(string: "https://trailgood.app/trail#there-is-no-such-trail")))
        let unknown = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'TrailGood doesn’t know this trail'"))
        XCTAssertTrue(unknown.firstMatch.waitForExistence(timeout: 20))
        app.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Cedar Run Nature Trail"].exists)

        // What is drawn makes way only for a trail that is there, and only when the hiker says so.
        go(to: "find", in: app)
        startDrawing(on: "Norway Ridge Pathway", in: app)
        let list = list(in: app)
        list.buttons.firstMatch.tap()
        XCTAssertTrue(question("Where to?", in: app).waitForExistence(timeout: 5))
        list.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Save route"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        app.open(try XCTUnwrap(URL(string: "https://trailgood.app/trail#there-is-no-such-trail")))
        XCTAssertTrue(unknown.firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Leave without saving?"].exists)
        app.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["Save route"].isEnabled)
        app.open(try XCTUnwrap(URL(string: "https://trailgood.app/trail#cedar-run-nature-trail")))
        XCTAssertTrue(app.buttons["Leave"].waitForExistence(timeout: 20))
        app.buttons["Leave"].tap()
        XCTAssertTrue(app.buttons["Favorite"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Cedar Run Nature Trail"].exists)
    }

    // MARK: Steps

    /// What iOS shows to choose AirDrop, Messages and so on.
    private func shareSheet(in app: XCUIApplication) -> XCUIElement {
        app.otherElements["ActivityListView"].firstMatch
    }

    private func closeTheShareSheet(in app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(shareSheet(in: app).waitForNonExistence(timeout: 10))
    }

    private func button(_ start: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func list(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["route-list"].firstMatch
    }

    /// Over the list, or in it once there are numbers.
    private func question(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    private func shape(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", name)).firstMatch
    }

    /// With the list when the trail is given: there one is chosen by its name.
    private func startDrawing(on hike: String? = nil, in app: XCUIApplication) {
        go(to: "plan", in: app)
        button("Draw a route", in: app).tap()
        XCTAssertTrue(app.buttons["List"].waitForExistence(timeout: 5))
        guard let hike else { return }
        app.buttons["List"].tap()
        choose(hike, in: app)
    }

    private func choose(_ hike: String, in app: XCUIApplication) {
        XCTAssertTrue(question("Where do you want to hike?", in: app).waitForTheTrails())
        let field = app.textFields["Trail or park"]
        field.tap()
        field.typeText(hike)
        let row = list(in: app).buttons.matching(NSPredicate(format: "label BEGINSWITH %@", hike)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(question("Where do you start?", in: app).waitForTheTrails())
    }

    /// The same way, also where there is a loop to choose.
    private func goBackToTheStart(in app: XCUIApplication) {
        app.buttons["Back to start"].tap()
        let same = button("There and back,", in: app)
        if same.waitForExistence(timeout: 2) { same.tap() }
    }

    /// Taps from the top of the map to the sheet until something is there.
    private func tapTheTrail(in app: XCUIApplication, along x: Double, until isDone: () -> Bool) {
        let map = app.descendants(matching: .any)["map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        for y in stride(from: 0.12, to: 0.74, by: 0.05) {
            if isDone() { return }
            map.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
            usleep(400_000)
        }
        XCTAssertTrue(isDone(), "No trail to tap")
    }

    /// It has a name by itself, and gets another one on its page.
    private func save(as name: String, suggested: String, in app: XCUIApplication) {
        app.buttons["Save route"].tap()
        XCTAssertTrue(app.staticTexts[suggested].waitForExistence(timeout: 10), "Not called \(suggested)")
        rename(name, in: app)
    }

    private func rename(_ name: String, in app: XCUIApplication) {
        let rename = app.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        scroll(to: rename, in: app)
        rename.tap()
        let field = app.textFields["route-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["Clear the name"].tap()
        field.typeText(name)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5))
    }

    /// Without the hikes and routes that a run before left, as when it failed. Only those of these tests.
    private func startClean(in app: XCUIApplication) {
        endAnyHike(in: app)
        deleteRoutes(in: app)
        go(to: "hikes", in: app)
        let hike = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS ' in '", route))
            .firstMatch
        for _ in 0..<4 {
            for _ in 0..<12 {
                guard hike.waitForExistence(timeout: 1) else { break }
                for _ in 0..<3 where !hike.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
                hike.tap()
                XCTAssertTrue(app.buttons["Delete this hike"].waitForExistence(timeout: 5))
                scroll(to: app.buttons["Delete this hike"], in: app)
                app.buttons["Delete this hike"].tap()
                // After the tests of Apple Health it can be there too, and then there are two ways to delete it.
                let (delete, here) = (app.buttons["Delete"], app.buttons["Delete only here"])
                if delete.waitForExistence(timeout: 2) { delete.tap() } else { here.tap() }
                XCTAssertTrue(app.buttons["Delete this hike"].waitForNonExistence(timeout: 5))
            }
            app.scrollViews.firstMatch.swipeUp()
        }
        go(to: "find", in: app)
    }

    private func deleteRoutes(in app: XCUIApplication) {
        go(to: "plan", in: app)
        // With a star left by a test that failed, "Your routes" may not be there.
        XCTAssertTrue(app.staticTexts["Favorites"].waitForExistence(timeout: 10))
        // They come once the trails are joined.
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 90))
        // The last ones are of a test that failed before it gave them a name.
        for name in [route, "Morning walk", "Cedar Run Nature Trail, ", "Norway Ridge Pathway, "] {
            // A route tells its shape, and a hike its day.
            let row = app.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@ AND NOT label CONTAINS ' in '", name)
            ).firstMatch
            guard row.waitForExistence(timeout: 1) else { continue }
            row.tap()
            let delete = app.buttons["Delete this route"]
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            scroll(to: delete, in: app)
            delete.tap()
            app.buttons["Delete"].tap()
            XCTAssertTrue(app.staticTexts["Favorites"].waitForExistence(timeout: 5))
        }
        go(to: "find", in: app)
    }
}
