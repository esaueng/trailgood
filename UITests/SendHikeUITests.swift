import XCTest

/// Sending a finished hike to help the map, into a folder in place of the service. Each test has a hike of its own, along the
/// trails of Norway Ridge, in a place that goes with the test.
@MainActor
final class SendHikeUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testShowsWhatGoesAndSendsNothingElse() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        app.launch()
        openTheHike(in: app)
        openSending(in: app)
        // Nothing leaves without the tap on "Send".
        XCTAssertEqual(try edition.sent(), [])
        let (near, far) = (try miles("goes, the blue line", in: app), try miles("stays here, the gray dots", in: app))
        XCTAssertTrue(near > 2 && far > 0.5 && near + far < 6.5, "\(near) and \(far)")

        // More left out, so less goes.
        raiseTheSheet(in: app)
        app.buttons["1 mile"].tap()
        XCTAssertTrue(app.buttons["1 mile"].isSelected)
        sleep(2)
        let less = try miles("goes, the blue line", in: app)
        XCTAssertLessThan(less, near - 0.5)

        app.buttons["Send"].tap()
        XCTAssertTrue(state("Sent. Thank you", in: app).waitForExistence(timeout: 10))
        let body = try XCTUnwrap(edition.sent().first)
        XCTAssertEqual(try edition.sent().count, 1)
        let line = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(Set(line.keys), ["format", "pieces"])
        let pieces = try XCTUnwrap(line["pieces"] as? [[[Double]]])
        XCTAssertTrue(pieces.joined().allSatisfy { $0.count == 2 })
        // A mile around the start, which is also the end.
        let start = Self.loop[0]
        let nearest = pieces.joined().map { point in
            hypot((point[0] - start.latitude) * 111_195, (point[1] - start.longitude) * 78_600)
        }.min()
        XCTAssertGreaterThan(try XCTUnwrap(nearest), 1609)

        // It is still known after a restart, and can be taken back.
        app.terminate()
        app.launch()
        openTheHike(in: app)
        XCTAssertTrue(app.buttons["Help the map with this hike, Sent"].exists)
        openSending(in: app)
        XCTAssertFalse(app.buttons["Send"].exists)
        app.buttons["Take it back"].tap()
        XCTAssertTrue(state("Taken back", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(try edition.sent(), [])
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 5))
    }

    func testWaitsForAConnection() throws {
        let edition = try editionWithAHike()
        try edition.setSending("offline", true)
        let app = edition.app()
        app.launch()
        openTheHike(in: app)
        openSending(in: app)
        send(in: app)
        XCTAssertTrue(state("Waiting for a connection", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(try edition.sent(), [])

        // What hasn't left can be kept here.
        app.buttons["Don’t send it"].tap()
        XCTAssertTrue(state("Taken back", in: app).waitForExistence(timeout: 5))
        send(in: app)
        XCTAssertTrue(state("Waiting for a connection", in: app).waitForExistence(timeout: 10))

        // By itself, once the app comes back with a connection.
        XCUIDevice.shared.press(.home)
        sleep(2)
        try edition.setSending("offline", false)
        app.activate()
        XCTAssertTrue(state("Sent. Thank you", in: app).waitForExistence(timeout: 15))
        XCTAssertEqual(try edition.sent().count, 1)

        // Taking it back waits too.
        try edition.setSending("offline", true)
        app.buttons["Take it back"].tap()
        XCTAssertTrue(state("Taking it back", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(try edition.sent().count, 1)
        try edition.setSending("offline", false)
        app.buttons["Try now"].tap()
        XCTAssertTrue(state("Taken back", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(try edition.sent(), [])
    }

    func testSaysWhenTheServerCannotTakeIt() throws {
        let edition = try editionWithAHike()
        try edition.setSending("full", true)
        let app = edition.app()
        app.launch()
        openTheHike(in: app)
        openSending(in: app)
        send(in: app)
        XCTAssertTrue(state("Not sent yet", in: app).waitForExistence(timeout: 10))
        try edition.setSending("full", false)
        app.buttons["Try now"].tap()
        XCTAssertTrue(state("Sent. Thank you", in: app).waitForExistence(timeout: 10))
    }

    /// The service takes only so much in a minute, so whoever deletes many hikes at once needs several rounds. Nobody has to tap or
    /// open the app again for that.
    func testTriesAgainByItself() throws {
        let edition = try editionWithAHike()
        try edition.setSending("full", true)
        let app = edition.app()
        app.launchEnvironment["HIKES_PAUSE"] = "3"
        app.launch()
        openTheHike(in: app)
        openSending(in: app)
        send(in: app)
        XCTAssertTrue(state("Not sent yet", in: app).waitForExistence(timeout: 10))
        // More than one try fails.
        sleep(7)
        XCTAssertEqual(try edition.sent(), [])
        try edition.setSending("full", false)
        XCTAssertTrue(state("Sent. Thank you", in: app).waitForExistence(timeout: 15))

        try edition.setSending("full", true)
        app.buttons["Take it back"].tap()
        XCTAssertTrue(state("Taking it back", in: app).waitForExistence(timeout: 5))
        sleep(4)
        XCTAssertEqual(try edition.sent().count, 1)
        try edition.setSending("full", false)
        XCTAssertTrue(state("Taken back", in: app).waitForExistence(timeout: 15))
        XCTAssertEqual(try edition.sent(), [])
    }

    /// Not even what is on its way goes on during a hike.
    func testAHikeThatBeginsStopsSending() throws {
        let edition = try editionWithAHike()
        try edition.setSending("slow", true)
        place(Self.onTrail)
        let app = edition.app()
        app.launch()
        openTheHike(in: app)
        openSending(in: app)
        send(in: app)
        for _ in 0..<20 where !edition.isSending("under-way") { usleep(500_000) }
        XCTAssertTrue(edition.isSending("under-way"))
        XCTAssertFalse(edition.isSending("stopped"))

        go(to: "hikes", in: app)
        startAnywhere(in: app, at: Self.onTrail)
        stand(at: Self.onTrail, until: "Hiking", in: app)
        XCTAssertTrue(edition.isSending("stopped"))
        // Nor does it begin again, also when the app is opened.
        try edition.setSending("slow", false)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        // Far enough to be saved.
        walk(Array(Self.trail))
        XCTAssertEqual(try edition.sent(), [])

        // By itself after the hike.
        app.buttons["Pause"].tap()
        app.buttons["End hike"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        for _ in 0..<15 where try edition.sent().isEmpty { sleep(1) }
        XCTAssertEqual(try edition.sent().count, 1)
    }

    /// The same for one that begins on the watch and comes to this iPhone.
    func testAHikeOnTheWatchStopsSending() throws {
        let edition = try editionWithAHike()
        try edition.setSending("offline", true)
        place(Self.onTrail)
        let app = edition.app()
        app.launch()
        openTheHike(in: app)
        openSending(in: app)
        send(in: app)
        XCTAssertTrue(state("Waiting for a connection", in: app).waitForExistence(timeout: 10))
        app.terminate()

        // It is on its way when the hike begins there.
        try edition.setSending("offline", false)
        try edition.setSending("slow", true)
        app.launchArguments += ["-otherDevice", "begins", "-otherTrail", "norway-ridge-pathway", "-otherWaits", "6"]
        app.launch()
        for _ in 0..<60 where !edition.isSending("under-way") { usleep(250_000) }
        XCTAssertTrue(edition.isSending("under-way"))
        XCTAssertFalse(edition.isSending("stopped"))
        let line = app.descendants(matching: .any)["other-device"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        XCTAssertEqual(line.label, "Recorded on your Apple Watch")
        XCTAssertTrue(edition.isSending("stopped"))
        // Nor does it begin again, also when the app is opened.
        try edition.setSending("slow", false)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        sleep(5)
        XCTAssertEqual(try edition.sent(), [])

        // By itself after the hike.
        if app.buttons["Not now"].firstMatch.exists { app.buttons["Not now"].firstMatch.tap() }
        endAnyHike(in: app)
        for _ in 0..<15 where try edition.sent().isEmpty { sleep(1) }
        XCTAssertEqual(try edition.sent().count, 1)
    }

    func testDeletingAHikeTakesItBack() throws {
        let edition = try editionWithAHike()
        let app = edition.app()
        app.launch()
        openTheHike(in: app)
        openSending(in: app)
        send(in: app)
        XCTAssertTrue(state("Sent. Thank you", in: app).waitForExistence(timeout: 10))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete this hike"].waitForExistence(timeout: 5))
        app.buttons["Delete this hike"].tap()
        let said = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'What you sent of it'")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 5))
        app.buttons["Delete"].firstMatch.tap()
        for _ in 0..<10 where try !edition.sent().isEmpty { sleep(1) }
        XCTAssertEqual(try edition.sent(), [])
    }

    func testAShortHikeIsNotSent() throws {
        // The first mile of it, all of it close to one of its ends.
        let edition = try editionWithAHike(along: Array(Self.loop.prefix(20)))
        let app = edition.app()
        app.launch()
        openTheHike(in: app)
        openSending(in: app)
        let why = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Too little of this hike'")).firstMatch
        XCTAssertTrue(why.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Send"].isEnabled)
    }

    // MARK: Helpers

    private func send(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Send"].wait(for: \.isEnabled, toEqual: true, timeout: 10))
        app.buttons["Send"].tap()
    }

    private func state(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'sending-state' AND label == %@", title)).firstMatch
    }

    private func miles(_ name: String, in app: XCUIApplication) throws -> Double {
        let number = figure(name, in: app)
        XCTAssertTrue(number.waitForExistence(timeout: 10))
        for _ in 0..<10 where number.label.hasPrefix("–") { sleep(1) }
        return try XCTUnwrap(Double(number.label.prefix { $0.isNumber || $0 == "." }), number.label)
    }
}

/// Also for the checks of accessibility.
@MainActor
extension XCTestCase {
    /// Once around the trails of Norway Ridge, 5.8 mi, from the parking and back there.
    static var loop: [Place] {
        """
        45.04288,-83.50571 45.04259,-83.50627 45.04216,-83.50614 45.04176,-83.50492 45.04142,-83.50455
        45.04113,-83.50247 45.04040,-83.50268 45.04004,-83.50329 45.03984,-83.50511 45.03956,-83.50572
        45.03970,-83.50750 45.03955,-83.50823 45.03912,-83.50896 45.03865,-83.50930 45.03824,-83.50877
        45.03801,-83.50887 45.03748,-83.50980 45.03680,-83.51046 45.03645,-83.51284 45.03608,-83.51361
        45.03603,-83.51445 45.03574,-83.51523 45.03567,-83.51638 45.03481,-83.51568 45.03419,-83.51572
        45.03393,-83.51599 45.03384,-83.51662 45.03397,-83.51776 45.03364,-83.51936 45.03237,-83.52048
        45.03231,-83.52232 45.03216,-83.52271 45.03221,-83.52374 45.03154,-83.52422 45.02996,-83.52365
        45.02978,-83.52313 45.02878,-83.52155 45.02817,-83.51997 45.02740,-83.51982 45.02655,-83.51901
        45.02601,-83.51873 45.02565,-83.51822 45.02549,-83.51715 45.02488,-83.51604 45.02444,-83.51578
        45.02407,-83.51583 45.02335,-83.51461 45.02283,-83.51465 45.02282,-83.51525 45.02342,-83.51610
        45.02334,-83.51833 45.02351,-83.51878 45.02415,-83.51934 45.02454,-83.51994 45.02536,-83.51986
        45.02587,-83.52071 45.02675,-83.52146 45.02730,-83.52246 45.02762,-83.52191 45.02822,-83.52232
        45.02885,-83.52167 45.02978,-83.52313 45.02996,-83.52365 45.03154,-83.52422 45.03191,-83.52305
        45.03189,-83.52220 45.03220,-83.52008 45.03238,-83.51986 45.03265,-83.51983 45.03276,-83.52010
        45.03364,-83.51936 45.03367,-83.51887 45.03353,-83.51838 45.03366,-83.51823 45.03355,-83.51778
        45.03332,-83.51774 45.03325,-83.51743 45.03348,-83.51724 45.03356,-83.51759 45.03373,-83.51760
        45.03376,-83.51543 45.03391,-83.51578 45.03404,-83.51515 45.03389,-83.51506 45.03390,-83.51462
        45.03418,-83.51524 45.03448,-83.51535 45.03472,-83.51518 45.03561,-83.51614 45.03573,-83.51607
        45.03574,-83.51523 45.03603,-83.51445 45.03608,-83.51361 45.03650,-83.51310 45.03663,-83.51314
        45.03763,-83.51543 45.03790,-83.51512 45.03798,-83.51466 45.03842,-83.51456 45.03942,-83.51361
        45.03990,-83.51342 45.04023,-83.51366 45.04045,-83.51412 45.04158,-83.51452 45.04188,-83.51492
        45.04246,-83.51634 45.04299,-83.51606 45.04274,-83.51490 45.04272,-83.51378 45.04290,-83.51353
        45.04260,-83.51338 45.04286,-83.51323 45.04287,-83.51210 45.04266,-83.51144 45.04236,-83.51127
        45.04262,-83.51057 45.04265,-83.50984 45.04289,-83.50898 45.04252,-83.50734 45.04245,-83.50624
        45.04259,-83.50627 45.04288,-83.50571
        """.split(whereSeparator: \.isWhitespace).map { place in
            let numbers = place.split(separator: ",").compactMap { Double($0) }
            return (numbers[0], numbers[1])
        }
    }

    func editionWithAHike(along places: [Place]? = nil) throws -> TestEdition {
        var edition = try TestEdition()
        let made = edition
        addTeardownBlock { @MainActor in made.remove() }
        edition.hike = ("norway-ridge-pathway", places ?? Self.loop)
        edition.sendsHikes = true
        return edition
    }

    func line(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Help the map with this hike'")).firstMatch
    }

    func openTheHike(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["tab-hikes"].firstMatch.waitForExistence(timeout: 45))
        go(to: "hikes", in: app)
        let hike = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Norway Ridge Pathway'")).firstMatch
        // With the largest text it is further down, and the list doesn't know it yet.
        _ = hike.waitForExistence(timeout: 10)
        for _ in 0..<6 where !hike.exists || !hike.isHittable { app.swipeUp() }
        hike.tap()
        XCTAssertTrue(app.buttons["Delete this hike"].waitForExistence(timeout: 20))
        sleep(1)
    }

    /// From the page of the hike.
    func openSending(in app: XCUIApplication) {
        raiseTheSheet(in: app)
        let line = line(in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        let end = app.buttons["Delete this hike"]
        for _ in 0..<12 where !line.isHittable || line.frame.maxY > end.frame.minY - 8 {
            app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        }
        line.tap()
        XCTAssertTrue(app.staticTexts["Help the map"].waitForExistence(timeout: 5))
        sleep(1)
    }
}
