import Foundation
import Testing
import WaterKit

@testable import TrailGoodWatch
@testable import TrailKit

/// The Action button in the app as it is. `ActionPressTests` of TrailKit has every case of what it decides.
@MainActor @Suite(.serialized)
final class ActionButtonTests {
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

    init() {
        let clock = clock
        phone = OtherDevice { clock.now }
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
        guard case .unseen(let hike, let notice) = model.ask else { return #expect(Bool(false), "Didn’t ask") }
        let question = StartQuestion.unseen(hike, notice)
        #expect(question.title == "May be private" && question.texts.first == hike.name)
        #expect(!question.texts.contains(notice.text) && model.session == nil)

        let old = try app(TestEdition(daysOld: 10))
        await old.press(.startHike, at: Self.start)
        guard case .unseen(let hike, let notice) = old.ask else { return #expect(Bool(false), "Didn’t ask") }
        #expect(StartQuestion.unseen(hike, notice).title == "Closures are old" && old.session == nil)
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
        try phone.start(try await hikeInTheApp(Self.cedarRun), edition: 3)
        let id = phone.hike?.recording.id
        let model = try app()
        let talk = Task {
            while !Task.isCancelled {
                clock.pass(1)
                model.companion.tick()
                await phone.tick()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        await model.press(.startHike, at: Self.start)
        talk.cancel()
        #expect(id != nil && model.session?.id == id && hikes.count == 1)
        #expect(model.ask == nil || model.ask?.id == "follow")
    }
}
