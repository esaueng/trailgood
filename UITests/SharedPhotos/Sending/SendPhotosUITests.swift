import ImageIO
import XCTest

/// Sending photos of a finished hike for other hikers, with a folder in place of the service and a made-up sign-in. Every picture is
/// drawn, and what is found in it is given.
@MainActor
final class SendPhotosUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testSendsPhotosAndTakesOneBack() throws {
        let (app, _, sent, _) = try world([(0.2, ""), (0.5, ""), (0.8, ""), (nil, "")])
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        // Without a photo there is nothing to show.
        XCTAssertFalse(sendLine(in: app).exists)
        addPhotos(in: app)
        XCTAssertTrue(small(4, of: 4, in: app).waitForExistence(timeout: 30))
        openSendingPhotos(in: app)
        let all = app.buttons.matching(identifier: "pick-photo")
        XCTAssertEqual(all.count, 4)
        XCTAssertTrue(all.element(boundBy: 0).wait(for: \.isEnabled, toEqual: true, timeout: 20))
        XCTAssertFalse(all.element(boundBy: 3).isEnabled)
        XCTAssertTrue(all.element(boundBy: 3).label.hasSuffix("No place"), all.element(boundBy: 3).label)
        XCTAssertFalse(app.buttons["Pick some photos"].isEnabled)
        pick([0, 1, 2], in: app)
        app.buttons["Look at 3 photos"].tap()

        // One after the other, and no way to send before the last one.
        XCTAssertTrue(app.staticTexts["Photo 1 of 3"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Next"].wait(for: \.isEnabled, toEqual: true, timeout: 20))
        XCTAssertFalse(sendButton(in: app).exists)
        XCTAssertTrue(app.staticTexts["blurred"].label.hasPrefix("We blurred 1 spot"), app.staticTexts["blurred"].label)
        let spot = app.sliders["spot"]
        bringUp(spot, in: app)
        let before = try XCTUnwrap(spot.value as? String)
        // From the middle, where its knob is at first. XCTest would look for that by the value, which is a sentence here.
        spot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1, thenDragTo: spot.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        XCTAssertNotEqual(spot.value as? String, before)
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Photo 2 of 3"].waitForExistence(timeout: 5))
        let leaveOut = app.buttons["Leave this photo out"]
        bringUp(leaveOut, in: app)
        leaveOut.tap()
        XCTAssertTrue(app.staticTexts["Photo 2 of 2"].waitForExistence(timeout: 5))
        let send = app.buttons["Send 2 photos"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        XCTAssertTrue(said("18 or older", in: app).exists)
        XCTAssertTrue(said("agree to the rules", in: app).exists)

        // Nothing has gone so far, and nothing goes without the yes and the sign-in.
        send.tap()
        XCTAssertTrue(app.staticTexts["Before your first photo"].waitForExistence(timeout: 5))
        XCTAssertTrue(said("a computer model at Cloudflare", in: app).exists)
        let rules = NSPredicate(format: "label BEGINSWITH 'The rules for photos'")
        XCTAssertTrue(app.descendants(matching: .any).matching(rules).firstMatch.exists)
        app.buttons["Not now"].tap()
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 5))
        // The list of what others show is another matter, and the app gets that by itself.
        XCTAssertEqual(sent.asked.filter { $0 != "list" }, [])
        send.tap()
        agree(in: app)
        XCTAssertTrue(app.staticTexts["Sign in to send"].waitForExistence(timeout: 5))
        XCTAssertEqual(sent.asked.filter { $0 != "list" }, [])
        tapApple(in: app)
        XCTAssertTrue(rows("Waiting", in: app).element(boundBy: 1).waitForExistence(timeout: 15))

        // What the contract says, and nothing else.
        let arrived = try sent.arrived()
        XCTAssertEqual(arrived.count, 2)
        for photo in arrived {
            XCTAssertEqual(Set(photo.keys), ["format", "id", "trail", "at", "month", "asked", "picture"])
            XCTAssertEqual(photo["trail"] as? String, "norway-ridge-pathway")
            XCTAssertEqual(photo["asked"] as? Int, 1)
            XCTAssertNotNil((photo["month"] as? String)?.wholeMatch(of: /20\d\d-[01]\d/))
            for degrees in try XCTUnwrap(photo["at"] as? [Double]) {
                XCTAssertEqual(degrees * 10_000, (degrees * 10_000).rounded(), accuracy: 1e-5)
            }
            let picture = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(photo["picture"] as? String)))
            XCTAssertLessThanOrEqual(picture.count, 1_000_000)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(picture as CFData, nil))
            let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            XCTAssertNil(
                (about[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
            XCTAssertNil(about[kCGImagePropertyGPSDictionary])
        }

        // What became of them, after a restart and in Settings too.
        let ids = arrived.compactMap { $0["id"] as? String }
        try sent.decide(ids[0], "published")
        try sent.decide(ids[1], "refused person")
        app.terminate()
        app.launch()
        openTheSentPhotos(in: app)
        XCTAssertTrue(rows("Shown to others", in: app).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(rows("Can’t be used", in: app).firstMatch.label.contains("There is a face in this photo"))
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Take it back'")).firstMatch
        bringUp(back, in: app)
        back.tap()
        XCTAssertTrue(rows("Shown to others", in: app).firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertEqual(try sent.arrived().compactMap { $0["id"] as? String }, [ids[1]])
        XCTAssertEqual(sent.asked.count { $0 == "send" }, 2)

        // Both can be picked again.
        closePages(in: app)
        openTheHike(in: app)
        raiseTheSheet(in: app)
        openSendingPhotos(in: app)
        XCTAssertEqual(app.buttons.matching(identifier: "pick-photo").count, 4)
    }

    func testBlursWhereTheHikerTaps() throws {
        let (app, _, sent, _) = try world([(0.5, "")])
        app.launch()
        lookAtPhotos([0], of: 1, in: app)
        openTheBlurs(in: app)
        let blurs = app.buttons.matching(identifier: "blur")
        XCTAssertTrue(blurs.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(blurs.count, 1)
        // The middle is blurred already, and the tap takes that away.
        let photo = app.images["photo-to-blur"]
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(blurs.firstMatch.waitForNonExistence(timeout: 5))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2)).tap()
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.7)).tap()
        XCTAssertTrue(blurs.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertEqual(blurs.element(boundBy: 0).label, "Blur 1 of 2, upper left")
        XCTAssertEqual(blurs.element(boundBy: 1).label, "Blur 2 of 2, lower right")
        app.buttons["Done"].tap()
        XCTAssertTrue(
            app.staticTexts["blurred"].wait(
                for: \.label, toEqual: "We found no face or number plate. We can miss some, so look closely.",
                timeout: 5))
        send(1, in: app)
        agree(in: app)
        tapApple(in: app)
        XCTAssertTrue(rows("Waiting", in: app).firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(try sent.arrived().count, 1)
    }

    func testWaitsForAConnectionAndSignsInAgain() throws {
        let (app, _, sent, _) = try world([(0.3, ""), (0.6, "")])
        app.launch()
        try sent.set("offline", true)
        sendTheFirst([0, 1], of: 2, in: app)
        XCTAssertTrue(rows("Not sent yet", in: app).element(boundBy: 1).waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Waiting for a connection."].waitForExistence(timeout: 10))
        XCTAssertEqual(try sent.arrived().count, 0)

        // Closed meanwhile. It goes by itself once the app is open again.
        app.terminate()
        try sent.set("offline", false)
        app.launch()
        for _ in 0..<20 where try sent.arrived().count < 2 { sleep(1) }
        XCTAssertEqual(try sent.arrived().count, 2)
        openTheSentPhotos(in: app)
        XCTAssertTrue(rows("Waiting", in: app).element(boundBy: 1).waitForExistence(timeout: 10))

        try sent.set("out", true)
        takeBack(in: app)
        XCTAssertTrue(app.staticTexts["sign-in-again"].waitForExistence(timeout: 10))
        XCTAssertTrue(rows("Taking it back", in: app).firstMatch.exists)
        XCTAssertEqual(try sent.arrived().count, 2)
        try sent.set("out", false)
        let signIn = app.buttons["Sign in"].firstMatch
        bringUp(signIn, in: app)
        signIn.tap()
        tapApple(in: app)
        XCTAssertTrue(rows("Taking it back", in: app).firstMatch.waitForNonExistence(timeout: 15))
        XCTAssertEqual(try sent.arrived().count, 1)
    }

    /// The hiker has changed the Apple Account of their iPhone. What they sent before isn't forgotten, and says what it waits for.
    func testWhatWasSentWithAnotherAppleAccount() throws {
        let (app, hikers, sent, _) = try world([(0.3, ""), (0.6, "")])
        app.launch()
        sendTheFirst([0, 1], of: 2, in: app)
        XCTAssertTrue(rows("Waiting", in: app).element(boundBy: 1).waitForExistence(timeout: 15))
        try sent.set("out", true)
        openTheSentPhotos(in: app)
        let again = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign in'")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        try sent.set("out", false)
        try hikers.signsIn(as: "another")
        bringUp(again, in: app)
        again.tap()
        tapApple(in: app)
        let unknown = rows("Not known", in: app)
        XCTAssertTrue(unknown.element(boundBy: 1).waitForExistence(timeout: 15))
        XCTAssertTrue(unknown.firstMatch.label.contains("with another Apple Account"), unknown.firstMatch.label)
        XCTAssertFalse(app.staticTexts["other-account"].exists)
        app.swipeDown()
        sleep(1)
        keepPicture(of: app, "Sent with another Apple Account")

        takeBack(in: app)
        let goes = rows("Taking it back", in: app).firstMatch
        XCTAssertTrue(goes.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["other-account"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Try now"].exists)
        XCTAssertEqual(try sent.arrived().count, 2)
        bringUp(app.staticTexts["other-account"], in: app)
        keepPicture(of: app, "It waits for another Apple Account")

        try hikers.signsIn(as: "hiker")
        let other = app.buttons["Sign in with another account"]
        bringUp(other, in: app)
        other.tap()
        tapApple(in: app)
        XCTAssertTrue(goes.waitForNonExistence(timeout: 15))
        XCTAssertTrue(rows("Waiting", in: app).firstMatch.exists)
        XCTAssertEqual(try sent.arrived().count, 1)
    }

    func testAsksAgainWhenTheServiceWantsAnotherYes() throws {
        let (app, _, sent, _) = try world([(0.3, "")])
        app.launch()
        try sent.set("ask", true)
        sendTheFirst([0], of: 1, in: app)
        let not = rows("Not sent", in: app).firstMatch
        XCTAssertTrue(not.waitForExistence(timeout: 10))
        XCTAssertTrue(not.label.contains("What you agree to before sending has changed"), not.label)
        try sent.set("ask", false)
        sleep(2)
        XCTAssertEqual(try sent.arrived().count, 0)
        pick([0], in: app)
        app.buttons["Look at 1 photo"].tap()
        send(1, in: app)
        agree(in: app)
        XCTAssertTrue(rows("Waiting", in: app).firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(try sent.arrived().count, 1)
    }

    func testAPhotoAndAHikeTakeTheirCopiesAlong() throws {
        let (app, _, sent, edition) = try world([(0.2, ""), (0.5, ""), (0.8, "")])
        app.launch()
        sendTheFirst([0, 1], of: 3, in: app)
        XCTAssertTrue(rows("Waiting", in: app).element(boundBy: 1).waitForExistence(timeout: 15))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(sendLine(in: app).wait(for: \.label, toEqual: "Show photos to other hikers, 2 sent", timeout: 5))
        let first = small(1, of: 3, in: app)
        reveal(first, in: app)
        first.tap()
        XCTAssertTrue(app.images["large-photo"].waitForExistence(timeout: 5))
        app.buttons["Remove this photo"].tap()
        XCTAssertTrue(
            said("The photo you sent to other hikers is taken back too", in: app).waitForExistence(timeout: 5))
        app.buttons["Remove"].tap()
        for _ in 0..<15 where try sent.arrived().count > 1 { sleep(1) }
        XCTAssertEqual(try sent.arrived().count, 1)
        // One that never went says nothing of it.
        app.swipeLeft()
        sleep(1)
        app.buttons["Remove this photo"].tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForExistence(timeout: 5))
        XCTAssertFalse(said("taken back too", in: app).exists)
        app.buttons["Keep it"].tap()
        app.buttons["Close"].firstMatch.tap()

        // Without a connection the hike goes at once, and the copy as soon as it can.
        try sent.set("offline", true)
        app.buttons["Delete this hike"].tap()
        XCTAssertTrue(
            said("The photo you sent to other hikers is taken back too", in: app).waitForExistence(timeout: 5))
        app.buttons["Delete"].firstMatch.tap()
        for _ in 0..<10 where try !files(of: edition).isEmpty { sleep(1) }
        XCTAssertEqual(try files(of: edition), [])
        openTheSentPhotos(in: app)
        XCTAssertTrue(rows("Taking it back", in: app).firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(try sent.arrived().count, 1)
        try sent.set("offline", false)
        let again = app.buttons["Try now"]
        bringUp(again, in: app)
        again.tap()
        XCTAssertTrue(rows("Taking it back", in: app).firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertEqual(try sent.arrived().count, 0)
    }

    func testAllHikesAndTheAccount() throws {
        let (app, hikers, sent, edition) = try world([(0.2, ""), (0.5, "")])
        app.launch()
        sendTheFirst([0], of: 2, in: app)
        XCTAssertTrue(rows("Waiting", in: app).firstMatch.waitForExistence(timeout: 15))
        openTheData(in: app)
        let delete = app.buttons["Delete all hikes"]
        scroll(to: delete, in: app)
        XCTAssertTrue(app.buttons["Photos you sent, 1"].exists)
        delete.tap()
        XCTAssertTrue(
            said("The photo you sent to other hikers is taken back too", in: app).waitForExistence(timeout: 5))
        app.buttons["Keep them"].tap()
        XCTAssertEqual(try sent.arrived().count, 1)

        // One account for both. What is on the phone follows, and the hiker's own photos stay.
        openTheSentPhotos(in: app)
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete your account'")).firstMatch
        bringUp(account, in: app)
        account.tap()
        XCTAssertTrue(said("The same goes for all photos you sent", in: app).waitForExistence(timeout: 5))
        tapApple(in: app)
        XCTAssertTrue(app.staticTexts["account-result"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["account-result"].label, "Your account is deleted.")
        XCTAssertFalse(rows("Waiting", in: app).firstMatch.exists)
        XCTAssertFalse(hikers.asked.contains("publish"))
        XCTAssertEqual(try files(of: edition).count, 4)
    }

    /// As it is for everybody until the switch is turned.
    func testSwitchedOffNothingIsThere() throws {
        let (app, _, _, _) = try world([(0.2, ""), (0.5, "")])
        app.launchEnvironment["PHOTOS_TO"] = nil
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(2, of: 2, in: app).waitForExistence(timeout: 30))
        reveal(small(2, of: 2, in: app), in: app)
        XCTAssertTrue(add(in: app).label.contains("They stay on this iPhone. TrailGood"), add(in: app).label)
        XCTAssertFalse(sendLine(in: app).exists)
        keepPicture(of: app, "20 Switched off, the page of a hike")
        let first = small(1, of: 2, in: app)
        // Now and then XCTest takes one that is in plain sight for one that can't be hit. A finger opens it.
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.images["large-photo"].waitForExistence(timeout: 5))
        app.buttons["Remove this photo"].tap()
        XCTAssertTrue(app.buttons["Keep it"].waitForExistence(timeout: 5))
        XCTAssertFalse(said("other hikers", in: app).exists)
        app.buttons["Keep it"].tap()
        app.buttons["Close"].firstMatch.tap()
        openTheData(in: app)
        let routes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Published routes'")).firstMatch
        bringUp(routes, in: app)
        XCTAssertFalse(sentLine(in: app).exists)
        XCTAssertFalse(said("photos to other hikers", in: app).exists)
        keepPicture(of: app, "21 Switched off, Your data")
        routes.tap()
        XCTAssertTrue(app.staticTexts["Your account"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'photos'")).firstMatch.exists)
    }
}

@MainActor
extension AccessibilityUITests {
    func testScreensOfSendingPhotos() throws { try lookAtPhotoSending("L", "light") }
    func testScreensOfSendingPhotosInDarkColors() throws { try lookAtPhotoSending("L", "dark") }
    func testScreensOfSendingPhotosWithTheLargestText() throws { try lookAtPhotoSending("AccessibilityXXXL", "light") }

    private func lookAtPhotoSending(_ textSize: String, _ colors: String) throws {
        let (app, _, sent, _) = try world([(0.2, ""), (0.5, ""), (nil, ""), (0.8, "")], isPlain: false)
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)", "-colors", colors,
        ]
        func look(_ screen: String, isSheet: Bool = false) throws {
            sleep(2)
            keepPicture(of: app, "\(screen), \(colors), \(textSize)")
            try audit(app, "\(screen), \(colors), \(textSize)", isSheet: isSheet)
        }
        /// To the end of what lies on top, for a picture only.
        func end(_ screen: String) {
            for _ in 0..<(textSize == "L" ? 2 : 7) {
                app.scrollViews.allElementsBoundByIndex.last?.swipeUp(velocity: .fast)
            }
            sleep(1)
            keepPicture(of: app, "\(screen), its end, \(colors), \(textSize)")
        }
        app.launch()
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(4, of: 4, in: app).waitForExistence(timeout: 30))
        reveal(sendLine(in: app), in: app)
        try look("Photos of a hike, to show")
        openSendingPhotos(in: app)
        let first = app.buttons.matching(identifier: "pick-photo").firstMatch
        XCTAssertTrue(first.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        pick([0, 1], in: app)
        try look("2 Pick")
        end("2 Pick")
        app.buttons["Look at 2 photos"].tap()
        XCTAssertTrue(app.staticTexts["Photo 1 of 2"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.images["ready-photo"].wait(for: \.label, toEqual: "The photo as others get it", timeout: 20))
        try look("3 Check a photo")
        bringUp(app.sliders["spot"], in: app)
        try look("4 The spot")
        openTheBlurs(in: app)
        XCTAssertTrue(app.buttons["blur"].firstMatch.waitForExistence(timeout: 10))
        app.images["photo-to-blur"].coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)).tap()
        try look("5 Blur", isSheet: true)
        app.buttons["Done"].tap()
        let next = app.buttons["Next"]
        if textSize != "L" { bringUp(next, in: app) }
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        next.tap()
        XCTAssertTrue(app.staticTexts["Photo 2 of 2"].waitForExistence(timeout: 5))
        let button = app.buttons["Send 2 photos"]
        XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        try look("6 The last one")
        if textSize != "L" { bringUp(button, in: app) }
        keepPicture(of: app, "6 The last one, its button, \(colors), \(textSize)")
        try sent.set("offline", true)
        button.tap()
        XCTAssertTrue(app.staticTexts["Before your first photo"].waitForExistence(timeout: 5))
        try look("7 Before the first photo", isSheet: true)
        end("7 Before the first photo")
        let how = app.buttons["How this works"]
        for _ in 0..<7 where !how.isHittable { app.scrollViews.allElementsBoundByIndex.last?.swipeDown() }
        how.tap()
        try look("8 How this works", isSheet: true)
        end("8 How this works")
        agree(in: app)
        XCTAssertTrue(app.staticTexts["Sign in to send"].waitForExistence(timeout: 5))
        try look("9 Sign in to send", isSheet: true)
        bringUp(app.buttons["apple"].firstMatch, in: app)
        tapApple(in: app)
        XCTAssertTrue(rows("Not sent yet", in: app).firstMatch.waitForExistence(timeout: 10))
        bringUp(rows("Not sent yet", in: app).firstMatch, in: app)
        try look("10 Waiting for a connection")
        try sent.set("offline", false)
        let again = app.buttons["Try now"]
        bringUp(again, in: app)
        again.tap()
        XCTAssertTrue(rows("Waiting", in: app).element(boundBy: 1).waitForExistence(timeout: 15))
        let ids = try sent.arrived().compactMap { $0["id"] as? String }
        try sent.decide(ids[0], "published")
        try sent.decide(ids[1], "refused home")
        openTheSentPhotos(in: app)
        XCTAssertTrue(rows("Shown to others", in: app).firstMatch.waitForExistence(timeout: 10))
        try look("11 Photos you sent")
        end("11 Photos you sent")
        try sent.decide(ids[0], "hidden")
        try sent.set("out", true)
        closePages(in: app)
        openTheSentPhotos(in: app)
        takeBack(in: app)
        XCTAssertTrue(app.staticTexts["sign-in-again"].waitForExistence(timeout: 10))
        bringUp(app.staticTexts["sign-in-again"], in: app)
        try look("12 Sign in again")
        openTheData(in: app)
        bringUp(sentLine(in: app), in: app)
        try look("13 Your data")
        openTheSentPhotos(in: app)
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete your account'")).firstMatch
        bringUp(delete, in: app)
        delete.tap()
        try look("14 Delete the account", isSheet: true)
        end("14 Delete the account")
    }
}

@MainActor
extension XCTestCase {
    // MARK: Steps

    /// A hike with photos to add, and one thing found in the middle of each.
    fileprivate func world(_ photos: [(at: Double?, name: String)], isPlain: Bool = true) throws -> (
        XCUIApplication, TestHikers, TestSentPhotos, TestEdition
    ) {
        let edition = try editionWithAHike()
        let (hikers, sent) = (try TestHikers(next: edition), try TestSentPhotos(next: edition))
        let app = edition.app()
        hikers.use(in: app)
        sent.use(in: app)
        try use(photos: photos, isPlain: isPlain, in: app)
        return (app, hikers, sent, edition)
    }

    fileprivate func sendLine(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Show photos to other hikers'")).firstMatch
    }

    /// From the page of the hike.
    fileprivate func openSendingPhotos(in app: XCUIApplication) {
        let line = sendLine(in: app)
        reveal(line, in: app)
        line.tap()
        XCTAssertTrue(app.staticTexts["Show photos to others"].waitForExistence(timeout: 5))
        sleep(1)
    }

    fileprivate func pick(_ photos: [Int], in app: XCUIApplication) {
        for index in photos {
            let photo = app.buttons.matching(identifier: "pick-photo").element(boundBy: index)
            XCTAssertTrue(photo.wait(for: \.isEnabled, toEqual: true, timeout: 20))
            bringUp(photo, in: app)
            photo.tap()
            XCTAssertTrue(photo.wait(for: \.isSelected, toEqual: true, timeout: 5))
        }
    }

    /// From the start of the app to the first of the photos as it would go.
    fileprivate func lookAtPhotos(_ photos: [Int], of count: Int, in app: XCUIApplication) {
        openTheHike(in: app)
        raiseTheSheet(in: app)
        addPhotos(in: app)
        XCTAssertTrue(small(count, of: count, in: app).waitForExistence(timeout: 30))
        openSendingPhotos(in: app)
        pick(photos, in: app)
        app.buttons["Look at \(photos.count == 1 ? "1 photo" : "\(photos.count) photos")"].tap()
        XCTAssertTrue(app.images["ready-photo"].waitForExistence(timeout: 10))
    }

    fileprivate func sendButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Send '")).firstMatch
    }

    /// Past all of them, and then the button.
    fileprivate func send(_ count: Int, in app: XCUIApplication) {
        for _ in 1..<max(count, 2) where count > 1 {
            XCTAssertTrue(app.buttons["Next"].wait(for: \.isEnabled, toEqual: true, timeout: 20))
            app.buttons["Next"].tap()
        }
        let send = app.buttons["Send \(count == 1 ? "1 photo" : "\(count) photos")"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        send.tap()
    }

    fileprivate func agree(in app: XCUIApplication) {
        let yes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Yes, send'")).firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 5))
        for _ in 0..<8 where !yes.isHittable { app.scrollViews.allElementsBoundByIndex.last?.swipeUp() }
        yes.tap()
    }

    fileprivate func tapApple(in app: XCUIApplication) {
        let apple = app.buttons["apple"].firstMatch
        XCTAssertTrue(apple.waitForExistence(timeout: 10))
        apple.tap()
    }

    /// The whole way for the first time, until they are on their way.
    fileprivate func sendTheFirst(_ photos: [Int], of count: Int, in app: XCUIApplication) {
        lookAtPhotos(photos, of: count, in: app)
        send(photos.count, in: app)
        agree(in: app)
        tapApple(in: app)
        XCTAssertTrue(app.staticTexts["Show photos to others"].waitForExistence(timeout: 10))
    }

    fileprivate func openTheBlurs(in app: XCUIApplication) {
        let blur = app.buttons["Blur more, or less"]
        XCTAssertTrue(blur.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        bringUp(blur, in: app)
        blur.tap()
        XCTAssertTrue(app.images["photo-to-blur"].waitForExistence(timeout: 5))
        sleep(1)
    }

    fileprivate func rows(_ state: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'sent-photo' AND label BEGINSWITH %@", "\(state),"))
    }

    fileprivate func takeBack(in app: XCUIApplication) {
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Take it back'")).firstMatch
        bringUp(back, in: app)
        back.tap()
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

    fileprivate func sentLine(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photos you sent'")).firstMatch
    }

    fileprivate func openTheSentPhotos(in app: XCUIApplication) {
        // After a start it takes a moment. On a page there is no bar.
        if !app.buttons["Close"].firstMatch.exists, !app.buttons["Back to Settings"].firstMatch.exists {
            XCTAssertTrue(app.buttons["tab-find"].firstMatch.waitForTheTrails())
        }
        openTheData(in: app)
        bringUp(sentLine(in: app), in: app)
        sentLine(in: app).tap()
        XCTAssertTrue(app.staticTexts["Your account"].waitForExistence(timeout: 5))
        sleep(1)
    }
}

/// The folder that is there in place of the service. `TestSentPhotoBox` in the app is the other side.
@MainActor
struct TestSentPhotos {
    private let folder: URL

    init(next edition: TestEdition) throws {
        folder = edition.folder.deletingLastPathComponent().appending(path: "SentPhotos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func use(in app: XCUIApplication) {
        app.launchEnvironment["PHOTOS_TO"] = folder.path
        app.launchEnvironment["PHOTOS_BLUR"] = "0.4,0.4,0.2,0.2"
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

    func arrived() throws -> [[String: Any]] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { try JSONSerialization.jsonObject(with: Data(contentsOf: $0)) as? [String: Any] }
    }

    func decide(_ id: String, _ state: String) throws {
        try Data(state.utf8).write(to: folder.appending(path: "\(id).state"))
    }
}
