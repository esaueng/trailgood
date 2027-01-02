import Foundation
import Testing
import WaterKit

@testable import TrailGoodWatch
@testable import TrailKit

/// The Action button in the app as it is. `ActionPressTests` of TrailKit has every case of what it decides.
@MainActor @Suite(.serialized)
final class ActionButtonTests {
    private typealias Route = TrailKit.Route

    private final class Link: PhoneLink {
        let (isActive, isNear) = (true, true)
        let onTheWay: Set<UUID> = []
        func send(_ file: URL, of hike: UUID) {}
        func takeBack(_ hike: UUID) {}
        func tell(_ message: [String: String]) {}
        func wake(at time: Date) {}
        func say(_ word: WatchWord) -> Bool { true }
    }

    private static let cedarRun = "cedar-run-nature-trail"
    /// Its parking.
    private static let start = Coordinate(latitude: 44.646303, longitude: -83.296375)
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let places = TestPlaces()
    private let clock = TestClock()
    private let phone: OtherDevice
    private var editions: [TestEdition] = []

    init() {
        let clock = clock
        phone = OtherDevice { clock.now }
        // The watch is alone, unless a test says something else.
        phone.isReachable = false
        // The simulator can be anywhere.
        UserDefaults.standard.set(true, forKey: "withoutLocation")
        UserDefaults.standard.set(true, forKey: "withoutFirstSteps")
    }

    deinit {
        for key in ["withoutLocation", "withoutFirstSteps"] { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: root)
    }

    private func app(_ edition: TestEdition? = nil) throws -> WatchModel {
        let edition = try edition ?? TestEdition()
        // The model reads from the edition after this helper returns.
        editions.append(edition)
        let key = try #require(SigningKey(id: "test", base64: edition.publicKey))
        let notes = StepNotes(folder: root.appending(path: "Steps"), build: "1")
        let (clock, places) = (clock, places)
        return WatchModel(
            root: root.appending(path: "Hikes"),
            library: .onWatch(root: root.appending(path: "Trails"), bundle: edition.inApp, notes: notes, key: key),
            own: OwnListStore(root: root.appending(path: "Own"), notes: notes), link: Link(), wire: phone,
            places: { places }, now: { clock.now })
    }

    private var hikes: [HikeRecording] { HikeStore(root: root.appending(path: "Hikes")).all() }

    /// Along the trail with 10 m between the fixes.
    private func walk(_ hike: Hike, _ count: Int = 40) throws {
        let line = try #require(hike.lines.max { $0.count < $1.count })
        for i in 0..<count {
            guard let place = OtherDevice.place(on: line, after: Double(i) * 10) else { return }
            places.onUpdate?(
                PlaceUpdate(
                    line: RawFormat.GPSLine(
                        ts: clock.now + 1 + Double(i) * 8, lat: place.latitude, lon: place.longitude, alt: 180, hacc: 5,
                        spd: 1.2)))
        }
    }

    /// The press comes while the app is still opening, as watchOS starts it for that.
    @Test func startsTheHikeThatBeginsHere() async throws {
        let model = try app()
        await model.press(.startHike, at: Self.start)
        // Only what watchOS has to ask itself can come before it, and that depends on the simulator.
        #expect(model.ask == nil || model.ask?.id == "permission")
        #expect((model.session?.recording.hikeID ?? model.ask?.hike.id) == Self.cedarRun)
        #expect(model.problem == nil && model.starting == nil)
        // A press is no answer to a question.
        if let ask = model.ask {
            await model.press(.startHike, at: Self.start)
            #expect(model.ask?.id == ask.id && model.session == nil && hikes.isEmpty)
        }
        if model.session != nil { model.discard() }
    }

    @Test func leavesTheChoiceToTheHiker() async throws {
        let model = try app()
        await model.open()
        for (calls, place) in [
            Coordinate(latitude: 44, longitude: -84), Coordinate(latitude: 44.92567, longitude: -84.31351),
        ].enumerated() {
            await model.press(.startHike, at: place)
            #expect(model.listCalls == calls + 1 && model.session == nil && model.ask == nil)
        }
        // The watch may not know where it is.
        await model.press(.startHike)
        #expect(model.listCalls == 3 && model.session == nil && model.ask == nil && model.problem == nil)
        // Nobody wanted a hike.
        await model.press(.wayBack, at: Self.start)
        #expect(model.listCalls == 3 && model.session == nil && model.ask == nil)
    }

    @Test func aRouteOfTheirOwnIsAChoiceToo() async throws {
        let line = [Self.start] + (try await hikeInTheApp(Self.cedarRun).lines.max { $0.count < $1.count } ?? [])
        try OwnListStore(root: root.appending(path: "Own")).keep(
            OwnList(routes: [Route(name: "Mine", savedAt: 1, line: line)]), number: 1)
        let model = try app()
        await model.press(.startHike, at: Self.start)
        #expect(model.own.list.routes.count == 1)
        #expect(model.listCalls == 1 && model.session == nil && model.ask == nil)
    }

    /// What the list says of a trail nobody has read then, so it is said before the hike starts.
    @Test func saysWhatIsKnownOfTheTrailFirst() async throws {
        let model = try app(TestEdition(doubted: [Self.cedarRun: "No record shows all of this land as public"]))
        await model.press(.startHike, at: Self.start)
        guard case .unseen(let hike, let notice, let doubts) = model.ask else {
            return #expect(Bool(false), "Didn’t ask")
        }
        let question = StartQuestion.unseen(hike, notice, doubts)
        #expect(question.title == "May be private" && question.texts.first == hike.name)
        #expect(!question.texts.contains(notice.text) && model.session == nil)

        let old = try app(TestEdition(daysOld: 10))
        await old.press(.startHike, at: Self.start)
        guard case .unseen(let hike, let notice, let none) = old.ask else { return #expect(Bool(false), "Didn’t ask") }
        #expect(StartQuestion.unseen(hike, notice, none).title == "Closures are old" && old.session == nil)
    }

    @Test func aClosedTrailIsNotStarted() async throws {
        let model = try app(TestEdition(closedSince: [Self.cedarRun]))
        await model.press(.startHike, at: Self.start)
        #expect(model.listCalls == 1 && model.session == nil && model.ask == nil && model.problem == nil)
    }

    @Test func leadsBackDuringAHike() async throws {
        let model = try app()
        await model.open()
        let hike = try await hikeInTheApp(Self.cedarRun)
        await model.begin(hike)
        let session = try #require(model.session)
        // There is no way back yet, and no second hike either.
        await model.press(.startHike, at: Self.start)
        #expect(!session.wantsWayBack && model.hikeCalls == 1)
        try walk(hike)
        #expect(session.guidance.offersWayBack)

        // A break stays one.
        model.pause()
        await model.press(.wayBack)
        #expect(session.recording.isPaused && !session.wantsWayBack && model.hikeCalls == 2)
        model.goOn()
        clock.pass(400)
        try walk(hike)

        for press in [ActionPress.wayBack, .wayBack, .startHike] {
            await model.press(press, at: Self.start)
            #expect(session.wantsWayBack && session.guidance.showsWayBack && !session.isEnded)
        }
        #expect(model.session === session && model.hikeCalls == 5 && model.listCalls == 0 && hikes.count == 1)
        // The one that was saved is still on the screen.
        model.end()
        #expect(session.isSaved)
        await model.press(.wayBack, at: Self.start)
        #expect(model.session === session && model.ask == nil)
        await model.press(.startHike, at: Coordinate(latitude: 44, longitude: -84))
        #expect(model.session == nil && model.listCalls == 1 && hikes.count == 1)
    }

    /// The press starts the app after a crash.
    @Test(arguments: [60.0, 18_000.0]) func startsNoSecondHikeAfterACrash(ago: Double) async throws {
        let edition = try TestEdition()
        let first = try app(edition)
        await first.open()
        guard case .ready(let trails) = first.state else { return #expect(Bool(false)) }
        let hike = try #require(try await trails.hike(Self.cedarRun))
        let recording = HikeRecording(
            hike: hike, startedAt: Date.now.timeIntervalSince1970 - ago - 60, edition: trails.number)
        let store = HikeStore(root: root.appending(path: "Hikes"))
        try store.save(recording)
        let writer = try store.writer(for: recording)
        writer.append(
            RawFormat.GPSLine(
                ts: recording.startedAt + 60, lat: Self.start.latitude, lon: Self.start.longitude, alt: 180, hacc: 5,
                spd: 1))
        #expect(writer.flushAndWait())

        let model = try app(edition)
        await model.press(.startHike, at: Self.start)
        #expect(hikes.map(\.id) == [recording.id] && hikes.first?.endedAt == nil && model.ask == nil)
        if ago < 3600 {
            #expect(model.session?.id == recording.id && model.hikeCalls == 1)
        } else {
            // "Still hiking?" waits for its answer.
            #expect(model.session == nil && model.forgotten?.id == recording.id && model.listCalls == 0)
        }
    }

    /// The iPhone has one under way, and says so once the press has opened the app.
    @Test func startsNoneBesideTheOneOnTheIPhone() async throws {
        phone.isReachable = true
        try phone.start(try await hikeInTheApp(Self.cedarRun), edition: 3)
        let model = try app()
        let talk = talk(with: model)
        await model.press(.startHike, at: Self.start)
        try await showsTheOneOfTheIPhone(model)
        talk.cancel()
    }

    /// Both say what they have to say, from `delay` seconds on.
    private func talk(with model: WatchModel, after delay: Double = 0) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(for: .seconds(delay))
            while !Task.isCancelled {
                clock.pass(1)
                model.companion.tick()
                await phone.tick()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func showsTheOneOfTheIPhone(_ model: WatchModel) async throws {
        let id = phone.hike?.recording.id
        // The press is over while that hike is still being opened.
        for _ in 0..<100 where model.session == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(id != nil && model.session?.id == id && hikes.count == 1)
        #expect(model.ask == nil || model.ask?.id == "follow")
    }

    /// Whether the hike has started, but for what watchOS has to ask itself.
    private func isStarted(_ model: WatchModel, _ id: String = cedarRun) -> Bool {
        (model.session?.recording.hikeID ?? model.ask?.hike.id) == id
            && (model.ask == nil || model.ask?.id == "permission")
    }

    private func isAtTheList(_ model: WatchModel) -> Bool {
        model.listCalls > 0 && model.session == nil && model.ask == nil && model.problem == nil && hikes.isEmpty
    }

    /// The press has opened the app, and the system isn't ready with the link yet.
    @Test func waitsForTheLinkToTheIPhone() async throws {
        (phone.isReady, phone.isReachable) = (false, false)
        try phone.start(try await hikeInTheApp(Self.cedarRun), edition: 3)
        let model = try app()
        await model.open()
        let phone = phone
        let link = Task {
            try? await Task.sleep(for: .seconds(1.5))
            (phone.isReady, phone.isReachable) = (true, true)
        }
        let talk = talk(with: model)
        await model.press(.startHike, at: Self.start)
        await link.value
        try await showsTheOneOfTheIPhone(model)
        talk.cancel()
    }

    /// The iPhone has said that it had none, and has begun one since.
    @Test func anOldWordOfTheIPhoneIsNoAnswer() async throws {
        phone.isReachable = true
        let model = try app()
        await model.open()
        for _ in 0..<3 {
            clock.pass(1)
            model.companion.tick()
            await phone.tick()
        }
        #expect(phone.heard > 0)
        try phone.start(try await hikeInTheApp(Self.cedarRun), edition: 3)
        let talk = talk(with: model, after: 2)
        await model.press(.startHike, at: Self.start)
        try await showsTheOneOfTheIPhone(model)
        talk.cancel()
    }

    @Test func startsOnceTheIPhoneHasSaidThatItHasNone() async throws {
        phone.isReachable = true
        let model = try app()
        let talk = talk(with: model)
        await model.press(.startHike, at: Self.start)
        talk.cancel()
        #expect(isStarted(model))
        if model.session != nil { model.discard() }
    }

    /// The system never says that there is none.
    @Test func startsOnAWatchWithoutAnIPhone() async throws {
        phone.isReady = false
        let model = try app()
        await model.press(.startHike, at: Self.start)
        #expect(isStarted(model))
        if model.session != nil { model.discard() }
    }

    /// Such as one with an older app.
    @Test func opensTheListWhenTheIPhoneDoesNotAnswer() async throws {
        (phone.isReachable, phone.isOld) = (true, true)
        let model = try app()
        await model.press(.startHike, at: Self.start)
        #expect(isAtTheList(model))
    }

    // MARK: What begins here

    private func keep(_ routes: [Route], _ number: Int64) throws {
        try OwnListStore(root: root.appending(path: "Own")).keep(OwnList(routes: routes), number: number)
    }

    /// Along the trail, from a place where nothing of ours begins.
    private func routeFromTheMiddle() async throws -> Route {
        let edition = try await Library.inTheApp().open(isHiking: false)
        let line = try #require(try await edition.hike(Self.cedarRun)?.lines.max { $0.count < $1.count })
        for i in line.indices.dropLast(20) where try await edition.hikes(beginningAt: line[i]).isEmpty {
            return Route(name: "Mine", savedAt: 1, line: Array(line[i...]))
        }
        throw CancellationError()
    }

    @Test func startsTheOnlyRouteThatBeginsHere() async throws {
        let route = try await routeFromTheMiddle()
        try keep([route], 1)
        let model = try app()
        await model.press(.startHike, at: route.line[0])
        #expect((model.session?.hike ?? model.ask?.hike)?.route?.id == route.id)
        #expect(model.ask == nil || model.ask?.id == "permission")
        if model.session != nil { model.discard() }
    }

    @Test func saysWhatIsKnownOfTheRouteFirst() async throws {
        let route = try await routeFromTheMiddle()
        try keep([route], 1)
        let model = try app(TestEdition(doubted: [Self.cedarRun: "No record shows all of this land as public"]))
        await model.press(.startHike, at: route.line[0])
        guard case .unseen(let hike, let notice, let doubts) = model.ask else {
            return #expect(Bool(false), "Didn’t ask")
        }
        let question = StartQuestion.unseen(hike, notice, doubts)
        #expect(question.title == "May be private" && question.texts.first == "Mine" && hike.route?.id == route.id)
        #expect(model.session == nil)
    }

    @Test func aRouteThatCanNotBeWalkedIsNotStarted() async throws {
        let route = try await routeFromTheMiddle()
        try keep([route], 1)
        let closed = try app(TestEdition(closedSince: [Self.cedarRun]))
        await closed.press(.startHike, at: route.line[0])
        #expect(closed.own.list.routes.count == 1 && isAtTheList(closed))

        // Nowhere near a trail.
        let far = Route(
            name: "Far", savedAt: 2,
            line: (0..<9).map { Coordinate(latitude: 43.5, longitude: -84.9 + Double($0) * 0.0004) })
        try keep([route, far], 2)
        let model = try app()
        await model.press(.startHike, at: far.line[0])
        #expect(model.own.list.routes.count == 2 && isAtTheList(model))
    }

    /// Taken away in the settings of the watch, a moment after the app has found it.
    @Test func aPlaceTheAppMayNotKnowAnyMoreDoesNotCount() async throws {
        let model = try app()
        await model.open()
        model.whereabouts.take(Self.start, at: .now, accuracy: 5)
        #expect(await model.whereabouts.lookExactly() == nil)
        await model.press(.startHike)
        #expect(isAtTheList(model))
    }

    // MARK: What changes meanwhile

    private func routeFromTheStart() async throws -> Route {
        let line = try await hikeInTheApp(Self.cedarRun).lines.max { $0.count < $1.count } ?? []
        return Route(name: "Mine", savedAt: 1, line: [Self.start] + line)
    }

    @Test func takesWhatIsWaitingBeforeItCounts() async throws {
        let model = try app()
        await model.open()
        try keep([try await routeFromTheStart()], 1)
        await model.press(.startHike, at: Self.start)
        #expect(model.own.list.routes.count == 1 && isAtTheList(model))
    }

    @Test func countsAgainWhenARouteCameMeanwhile() async throws {
        let model = try app()
        await model.open()
        let hike = try await hikeInTheApp(Self.cedarRun, withHeights: true)
        let counted = try #require(await model.count(at: Self.start))
        #expect(counted.here.hikes.map(\.id) == [Self.cedarRun] && counted.here.routes == 0)
        try keep([try await routeFromTheStart()], 1)
        await model.begin(hike, as: counted)
        #expect(isAtTheList(model))
        // Whoever has seen the hike and tapped its button starts it all the same.
        await model.begin(hike)
        #expect(model.session?.recording.hikeID == Self.cedarRun)
        model.discard()
    }

    @Test func startsWhenItIsStillTheOnlyOne() async throws {
        let model = try app()
        await model.open()
        let hike = try await hikeInTheApp(Self.cedarRun, withHeights: true)
        let counted = try #require(await model.count(at: Self.start))
        // One that begins somewhere else.
        try keep([try await routeFromTheMiddle()], 1)
        await model.begin(hike, as: counted)
        #expect(model.own.list.routes.count == 1 && model.session?.recording.hikeID == Self.cedarRun)
        #expect(model.listCalls == 0)
        model.discard()
    }

    /// Until nothing is about to start any more.
    private func settled(_ model: WatchModel) async throws {
        for _ in 0..<200 where model.starting != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.starting == nil)
    }

    private func asked(_ model: WatchModel) async throws -> WatchModel.Ask {
        await model.press(.startHike, at: Self.start)
        guard let ask = model.ask, case .unseen = ask else { throw CancellationError() }
        return ask
    }

    /// As the iPhone sends them.
    private func newerTrails(of edition: TestEdition, to model: WatchModel) async throws {
        final class Phone: WatchEnd {
            var folder: URL?
            var word: EditionWord?
            let aside = AsideWord([])
            var parcel: URL?
            func send(_ parcel: URL, of edition: Int) { self.parcel = parcel }
            func takeBack() {}
        }
        let key = try #require(SigningKey(id: "test", base64: edition.publicKey))
        let here = Library.onWatch(root: root.appending(path: "Trails"), bundle: edition.inApp, key: key)
        _ = try await here.open(isHiking: false)
        let phone = Phone()
        (phone.folder, phone.word) = (root.appending(path: "OnTheIPhone"), await here.word)
        try FileManager.default.createDirectory(at: #require(phone.folder), withIntermediateDirectories: true)
        let there = Library.onWatch(root: root.appending(path: "Phone"), bundle: edition.folder, key: key)
        await EditionSender(link: phone).offer(try await there.open(isHiking: false))
        try here.keep(parcel: #require(phone.parcel))
        await model.takeTrails()
    }

    @Test func asksOnlyOnceAboutTheSame() async throws {
        let model = try app(TestEdition(doubted: [Self.cedarRun: "No record shows all of this land as public"]))
        let ask = try await asked(model)
        model.startAsAsked(ask)
        try await settled(model)
        // However long the hiker has read.
        #expect(isStarted(model) && model.counted?.until == nil && model.listCalls == 1)
        if model.session != nil { model.discard() }
    }

    @Test func countsARouteThatCameDuringTheQuestion() async throws {
        let model = try app(TestEdition(doubted: [Self.cedarRun: "No record shows all of this land as public"]))
        let ask = try await asked(model)
        try keep([try await routeFromTheStart()], 1)
        await model.takeTrails()
        model.startAsAsked(ask)
        try await settled(model)
        #expect(model.own.list.routes.count == 1 && isAtTheList(model) && model.listCalls == 2)
    }

    /// The hiker has read that the closures are old, and not that the land may be private.
    @Test func opensTheListWhenThereIsSomethingNewToSay() async throws {
        let edition = try TestEdition(
            daysOld: 0, daysOldInApp: 10, doubted: [Self.cedarRun: "No record shows all of this land as public"])
        let model = try app(edition)
        let ask = try await asked(model)
        try await newerTrails(of: edition, to: model)
        guard case .ready(let now) = model.state else { return #expect(Bool(false)) }
        #expect(now.outline(Self.cedarRun)?.mayBePrivate != nil)
        model.startAsAsked(ask)
        try await settled(model)
        #expect(isAtTheList(model) && model.listCalls == 2)
    }

    /// The iPhone had none when it was asked, and has begun one since.
    @Test func givesWayToAHikeThatIsOnItsWay() async throws {
        phone.isReachable = true
        let model = try app()
        await model.open()
        await phone.tick()
        let hike = try await hikeInTheApp(Self.cedarRun, withHeights: true)
        let counted = try #require(await model.count(at: Self.start))
        try phone.start(hike, edition: 3)
        let begin = Task { await model.begin(hike, as: counted) }
        while !model.isBeginning, model.session == nil { await Task.yield() }
        #expect(model.isBeginning && model.session == nil)
        let phone = phone
        let talk = Task { await phone.tick() }
        await begin.value
        let id = phone.hike?.recording.id
        #expect(model.session == nil || model.session?.id == id)
        await talk.value
        // The time stands still here, so it isn't tried a second time.
        for _ in 0..<60 where model.session == nil { try await Task.sleep(for: .milliseconds(50)) }
        try await showsTheOneOfTheIPhone(model)
    }

    // MARK: What takes too long

    /// Whoever looks at the time only now and then can come too late.
    @Test func looksAtTheTimeRightBeforeItRecords() async throws {
        let model = try app()
        await model.open()
        let hike = try await hikeInTheApp(Self.cedarRun, withHeights: true)
        var counted = try #require(await model.count(at: Self.start))
        counted.until = .now
        await model.begin(hike, as: counted)
        #expect(model.session == nil && hikes.isEmpty && model.problem == nil)
        // The hiker has answered a question.
        counted.until = nil
        await model.begin(hike, as: counted)
        #expect(model.session?.recording.hikeID == Self.cedarRun)
        model.discard()
    }

    /// watchOS has given up, or the press was taken back.
    @Test(arguments: [true, false]) func nothingStartsLaterThanTheButtonAnswers(isCancelled: Bool) async throws {
        let model = try app()
        await model.open()
        let press = Task { await model.press(.startHike, at: Self.start) }
        while model.starting == nil, model.ask == nil, model.session == nil { await Task.yield() }
        #expect(model.starting != nil)
        if isCancelled { press.cancel() } else { model.answers = .zero }
        await press.value
        for _ in 0..<200 where model.starting != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.starting == nil && isAtTheList(model))
        // The next press isn't kept from anything by that.
        model.answers = .seconds(25)
        await model.press(.startHike, at: Self.start)
        #expect(isStarted(model))
        if model.session != nil { model.discard() }
    }
}
