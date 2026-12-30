import Foundation
import Testing
import WaterKit

@testable import TrailGoodWatch
@testable import TrailKit

/// The watch app as it is, with a hike that is on a stand-in for the iPhone too.
@MainActor
struct OneHikeOnTheWatchTests {
    /// What goes to the iPhone once a hike is over.
    private final class Link: PhoneLink {
        var isActive = true
        var isNear = true
        var onTheWay: Set<UUID> = []
        var sent: [UUID] = []
        func send(_ file: URL, of hike: UUID) {
            onTheWay.insert(hike)
            sent.append(hike)
            try? FileManager.default.removeItem(at: file)
        }
        func takeBack(_ hike: UUID) { onTheWay.remove(hike) }
        func tell(_ message: [String: String]) {}
        func say(_ word: WatchWord) -> Bool { true }
        func wake(at time: Date) {}
    }

    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let clock = TestClock()
    private let phone: OtherDevice
    private let places = TestPlaces()
    private let link = Link()

    init() {
        let clock = clock
        phone = OtherDevice { clock.now }
    }

    private func opened() async -> WatchModel {
        let (clock, places) = (clock, places)
        let model = WatchModel(
            root: root, library: .inTheApp(root: root.appending(path: "Trails")), link: link, wire: phone,
            places: { places }, now: { clock.now })
        await model.open()
        return model
    }

    private func pass(_ seconds: Int, _ model: WatchModel) async {
        for _ in 0..<seconds {
            clock.pass(1)
            model.companion.tick()
            await phone.tick()
        }
    }

    /// Along the trail with 10 m between the fixes.
    private func fixes(on hike: Hike, _ range: Range<Int>, from start: Double) -> [RawFormat.GPSLine] {
        let line = hike.lines.max { $0.count < $1.count } ?? []
        return range.compactMap { i in
            guard let place = OtherDevice.place(on: line, after: Double(i) * 10) else { return nil }
            return RawFormat.GPSLine(
                ts: start + 1 + Double(i) * 8, lat: place.latitude, lon: place.longitude, alt: 180, hacc: 5, spd: 1.2)
        }
    }

    @Test func showsTheHikeOfTheIPhoneByItself() async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let model = await opened()
        #expect(model.session == nil && model.companion.line == nil)
        try phone.start(hike, edition: 3)
        let start = clock.now
        await pass(2, model)
        let session = try #require(model.session)
        #expect(session.isFollowing && session.hike.lines == hike.lines && session.recording.edition == 3)
        #expect(model.companion.line == "Recorded on your iPhone" && !places.isOn)
        // Nothing the iPhone has asked is asked again: only what watchOS has to ask itself.
        #expect(model.ask == nil || model.ask?.id == "follow")

        for line in fixes(on: hike, 0..<40, from: start) { phone.take(line) }
        clock.pass(320)
        await pass(32, model)
        #expect(session.tracker.distance > 50)
        #expect(
            session.tracker.distance
                == HikeStore.replay(try #require(phone.hike).lines.map(\.fix), of: session.recording).distance)

        model.pause()
        await pass(2, model)
        #expect(session.recording.isPaused && phone.hike?.recording.isPaused == true)
        model.goOn()
        await pass(2, model)
        model.end()
        #expect(!session.isEnded)
        await pass(3, model)
        // The hiker sees that it is saved, and the iPhone has the same.
        #expect(model.session === session && session.isEnded && session.isSaved)
        #expect(phone.saved.count == 1 && phone.saved.first?.recording.endedAt == session.recording.endedAt)
        #expect(HikeStore(root: root).all().count == 1)
    }

    @Test func startsOnTheWatchAndEndsOnTheIPhone() async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let model = await opened()
        await model.begin(hike)
        let session = try #require(model.session)
        #expect(!session.isFollowing && places.isOn && model.problem == nil)
        let start = clock.now
        for line in fixes(on: hike, 0..<30, from: start) { places.onUpdate?(PlaceUpdate(line: line)) }
        clock.pass(240)
        await pass(32, model)
        #expect(phone.hike?.lines.count == 30 && phone.hike?.recording.id == session.id)
        phone.press(.end)
        await pass(3, model)
        #expect(session.isEnded && session.isSaved && !places.isOn)
        #expect(phone.saved.count == 1 && phone.saved.first?.lines.count == 30)
    }

    /// The closures are those of the device it was started on, also when the watch has other trails.
    @Test func neverWarnsLessThanTheIPhone() async throws {
        let all = try await Library.inTheApp().open(isHiking: false)
        let closed = try #require(all.hikes.first { $0.access.status == .partlyClosed })
        var hike = try #require(try await all.hike(closed.id))
        hike.name = "As the iPhone has it"
        let model = await opened()
        try phone.start(hike, edition: all.number + 5)
        await pass(2, model)
        let session = try #require(model.session)
        #expect(session.hike.name == hike.name && session.hike.sections == hike.sections && !hike.sections.isEmpty)
        #expect(session.hike.hasSameClosures(as: hike))
        // It is known already, so nobody asks here whether to start all the same.
        #expect(model.ask == nil || model.ask?.id == "follow")
        model.discard()
        await pass(2, model)
        #expect(model.session == nil && HikeStore(root: root).all().isEmpty)
    }

    /// The watch app was closed while the iPhone recorded, for longer than a hike goes on by itself.
    @Test func goesOnFollowingWhenOpenedAgain() async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let model = await opened()
        try phone.start(hike, edition: 3)
        let start = clock.now
        await pass(2, model)
        let id = try #require(model.session?.id)
        for line in fixes(on: hike, 0..<8, from: start) { phone.take(line) }
        clock.pass(160)
        await pass(31, model)
        model.session?.keepAll()
        phone.app = nil
        for line in fixes(on: hike, 8..<40, from: start) { phone.take(line) }

        let again = await opened()
        #expect(again.session?.id == id && again.session?.isFollowing == true && again.forgotten == nil)
        #expect(again.problem == nil && !places.isOn)
        await pass(35, again)
        let (before, after) = (model.session?.tracker.distance ?? 0, again.session?.tracker.distance ?? 0)
        let lines = again.session.flatMap { session in
            session.keepAll()
            return try? HikeStore(root: root).copy(of: session.recording).lines.count
        }
        #expect(lines == 40)
        let all = try #require(phone.hike)
        let replayed = [8, 40].map { HikeStore.replay(all.lines.prefix($0).map(\.fix), of: all.recording).distance }
        #expect([before, after] == replayed && after > before + 50)
        phone.press(.end)
        await pass(3, again)
        #expect(again.session?.isEnded == true && HikeStore(root: root).all().count == 1)
    }

    /// The iPhone says that somebody looks at the hike there, and that opens the watch app. Until it is open the contact is lost and
    /// back, and nobody knows whether they still look.
    @Test(arguments: [true, false]) func aLookThatWaitedForTheAppToOpenIsOld(isLost: Bool) async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let model = await opened()
        try phone.start(hike, edition: 3)
        await pass(2, model)
        let id = try #require(model.session?.id)
        model.session?.keepAll()
        phone.look(true)
        var words: [Data] = []
        phone.link = {
            words.append($0)
            return []
        }
        await pass(3, model)
        let word = try #require(words.last)
        phone.app = nil

        let (clock, places) = (clock, places)
        let again = WatchModel(
            root: root, library: .inTheApp(root: root.appending(path: "Trails")), link: link, wire: phone,
            places: { places }, now: { clock.now })
        let hears = try #require(again.sender.onWord)
        var hasBegun = false
        let reads = Task {
            hasBegun = true
            await hears(word)
        }
        while !hasBegun { await Task.yield() }
        #expect(again.session == nil)
        if isLost {
            again.companion.reachabilityChanged()
            again.companion.reachabilityChanged()
        }
        await reads.value
        #expect(again.session?.id == id)
        again.companion.measured(.init(beats: 120, at: clock.now), of: id)
        await pass(10, again)
        #expect(phone.pair.heart?.beats == (isLost ? nil : 120))
    }

    /// The iPhone's battery is empty. The watch goes on, and the hike is one.
    @Test func recordsOnceTheIPhoneIsGone() async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let model = await opened()
        try phone.start(hike, edition: 3)
        let start = clock.now
        await pass(2, model)
        for line in fixes(on: hike, 0..<20, from: start) { phone.take(line) }
        clock.pass(160)
        await pass(31, model)
        phone.isReachable = false
        await pass(90, model)
        let session = try #require(model.session)
        #expect(!session.isFollowing && places.isOn)
        #expect(model.companion.line?.contains("Your Apple Watch records now.") == true)
        for line in fixes(on: hike, 40..<60, from: start) { places.onUpdate?(PlaceUpdate(line: line)) }
        model.end()
        #expect(session.isEnded && session.isSaved)
        let copy = try HikeStore(root: root).copy(of: session.recording)
        #expect(copy.lines.count == 40 && HikeStore(root: root).all().count == 1)
        // It waits for the workout, and then goes to the iPhone as every hike does.
        while link.sent.isEmpty, model.sender.isHiking { try await Task.sleep(for: .milliseconds(100)) }
    }

    /// What was saved is still on the screen when the next hike begins on the iPhone, or when the last one goes on there.
    @Test(arguments: [true, false]) func aSavedHikeMakesRoom(isAnother: Bool) async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let model = await opened()
        await model.begin(hike)
        let first = try #require(model.session)
        let start = clock.now
        for line in fixes(on: hike, 0..<20, from: start) { places.onUpdate?(PlaceUpdate(line: line)) }
        clock.pass(160)
        await pass(32, model)
        phone.isReachable = false
        if !isAnother { await pass(90, model) }
        model.end()
        #expect(model.session === first && first.isSaved)
        if isAnother {
            phone.isReachable = true
            await pass(5, model)
            try phone.start(hike, edition: 3)
            await pass(3, model)
        } else {
            for line in fixes(on: hike, 40..<80, from: start) { phone.take(line) }
            phone.isReachable = true
            model.companion.reachabilityChanged()
            await pass(35, model)
            phone.keep()
            await pass(35, model)
        }
        let now = try #require(model.session)
        #expect(now !== first && !now.isEnded && now.isFollowing && (now.id == first.id) != isAnother)
        #expect(model.sender.isHiking && model.problem == nil)
        // What was still being done with the one that was over changes nothing.
        try await Task.sleep(for: .seconds(1))
        #expect(model.session === now && model.sender.isHiking)
        let store = HikeStore(root: root)
        #expect(store.all().filter { $0.endedAt == nil }.map(\.id) == [now.id])
        // The iPhone now says that it has the file of the hike as it was when it was first over. That is no longer all of it.
        let end = try #require(first.recording.endedAt)
        clock.pass(60)
        phone.press(.end)
        await pass(3, model)
        #expect(now.isEnded && now.isSaved)
        while store.saved(now.id)?.endedAt == nil || model.sender.isHiking {
            try await Task.sleep(for: .milliseconds(50))
        }
        model.sender.release(now.id)
        // Where Health is allowed it can have a workout by now, and the iPhone says which one came with it.
        let workout = store.saved(now.id)?.healthWorkout
        model.sender.isSaved(now.id, with: workout, endedAt: isAnother ? now.recording.startedAt : end)
        #expect(store.saved(now.id) != nil)
        model.sender.isSaved(now.id, with: workout, endedAt: now.recording.endedAt)
        #expect(store.saved(now.id) == nil)
    }

    /// The hiker presses Start on the watch while the hike from the iPhone is just coming, or a moment before it does. Whichever
    /// is first, there is one hike in the end, and nothing changes under it.
    @Test(arguments: [0, 1, 4, 16, 64, 256, 1024], [true, false])
    func neverOpensTwoAtOnce(turns: Int, isFirstHere: Bool) async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let model = await opened()
        try phone.start(hike, edition: 3)
        for line in fixes(on: hike, 0..<40, from: clock.now - 400) { phone.take(line) }
        // Just when the first of them is being opened.
        func opens(_ turns: Int) async {
            for _ in 0..<100_000 where !model.sender.isHiking { await Task.yield() }
            for _ in 0..<turns { await Task.yield() }
        }
        let here = Task {
            if !isFirstHere { await opens(turns) }
            await model.begin(hike)
        }
        let there = Task {
            if isFirstHere { await opens(turns) }
            await pass(3, model)
        }
        await here.value
        await there.value
        if !isFirstHere {
            // The one from the iPhone was being opened already, so none was begun here.
            #expect(model.session?.id == phone.hike?.recording.id && model.problem == nil)
            #expect(HikeStore(root: root).all().count == 1)
        }
        await pass(60, model)
        let session = try #require(model.session)
        #expect(session.id == phone.hike?.recording.id && session.isFollowing && !session.isEnded)
        #expect(model.sender.isHiking && !places.isOn)
        #expect(HikeStore(root: root).all().map(\.id) == [session.id])
        model.discard()
    }

    /// What was started here a moment ago without a word from the iPhone gives way to the hike that is under way there.
    @Test func showsTheHikeThatIsUnderWay() async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let model = await opened()
        phone.isReachable = false
        try phone.start(hike, edition: 3)
        for line in fixes(on: hike, 0..<40, from: clock.now - 400) { phone.take(line) }
        await model.begin(hike)
        phone.isReachable = true
        model.companion.reachabilityChanged()
        await pass(4, model)
        #expect(model.session?.id == phone.hike?.recording.id)
        #expect(model.problem == "A hike is already under way on your iPhone. Here it is.")
        #expect(HikeStore(root: root).all().count == 1)
        model.discard()
    }
}
