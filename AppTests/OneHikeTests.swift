import Foundation
import Testing
import WaterKit

@testable import TrailKit

#if os(watchOS)
    @testable import TrailGoodWatch
#endif

/// Gives the places that a test wants.
@MainActor
final class TestPlaces: PlaceSource {
    private(set) var onUpdate: ((PlaceUpdate) -> Void)?
    var isOn: Bool { onUpdate != nil }
    func start(_ onUpdate: @escaping (PlaceUpdate) -> Void) { self.onUpdate = onUpdate }
    func stop() { onUpdate = nil }
}

/// Time that a test can move on.
@MainActor
final class TestClock {
    private(set) var ahead = 0.0
    var now: Double { Date.now.timeIntervalSince1970 + ahead }
    func pass(_ seconds: Double) { ahead += seconds }
}

/// The app as far as a hike on two devices needs it, without a screen.
@MainActor
private final class TestHost: HikeHost {
    var session: HikeSession?
    weak var companion: HikeCompanion?
    let store: HikeStore
    let places = TestPlaces()
    var mayLocate = true
    private(set) var said: [String] = []
    private(set) var announced = 0
    private(set) var asks = 0
    private(set) var saved = 0
    /// Warnings of something closed.
    private(set) var closed: [String] = []
    /// Turns.
    private(set) var turns: [String] = []
    var trails: Edition?

    init(store: HikeStore) { self.store = store }

    /// What was saved stays on the screen, as on the watch.
    var showsWhatWasSaved = false
    /// Whether a warning gets to the hiker, and what waits for that.
    var givesWarnings = true
    private(set) var ungiven: [@MainActor () -> Void] = []

    func follow(_ copy: HikeCopy, on handed: HandedHike) async throws {
        session = try await HikeSession.follow(copy, on: handed, store: store, places: places)
    }
    func perform(_ kind: HikeWord.Order.Kind) {
        switch kind {
        case .pause: session?.pause()
        case .goOn: session?.goOn()
        case .end: if session?.end() == true { hasEnded() }
        case .drop:
            let id = session?.id
            leave(isDeleted: true)
            if let id { companion?.dropped(id) }
        }
    }
    func end(at end: HikeTracker.End, fixes: Int, isGuess: Bool) {
        if session?.end(at: end, fixes: fixes, isGuess: isGuess) == true { hasEnded() }
    }
    func hasEnded() { (session, saved) = (showsWhatWasSaved ? session : nil, saved + 1) }
    func leave(isDeleted: Bool) {
        if isDeleted { try? session?.discard() } else { session?.end() }
        session = nil
    }
    func hasChanged() {}
    func goOn(with recording: HikeRecording) async {
        guard let hike = try? store.paper(of: recording.id)?.value(HandedHike.self).hike else { return }
        session = try? await HikeSession.resume(recording, hike: hike, store: store, places: places)
    }
    func askIfStillHiking() { asks += 1 }
    func say(_ text: String) { said.append(text) }
    func announce(_ warning: Warning, given: @escaping @MainActor () -> Void) {
        if warning.event == .offTrail { announced += 1 }
        if warning.isTurn { turns.append(warning.notification?.content.title ?? "") }
        if warning.isClosure { closed.append(warning.notification?.content.title ?? "") }
        if givesWarnings { given() } else { ungiven.append(given) }
    }
    func heard(from hike: HikeSession?) {}
}

/// One hike on this device and on a stand-in for the other one. The same tests run in the iPhone app and in the watch app, so each
/// of them is once the one that records.
@MainActor
struct OneHikeTests {
    private static let line = [
        Coordinate(latitude: 45, longitude: -83.5), Coordinate(latitude: 45.05, longitude: -83.5),
    ]
    static let hike = Hike(
        id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 3.5,
        access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
        confidence: .unverified, issues: [], lines: [line])

    private let clock = TestClock()
    private let directory: TestFolder
    private let store: HikeStore
    private let host: TestHost
    private let there: OtherDevice
    private let companion: HikeCompanion
    private let begunAt = Date.now.timeIntervalSince1970

    init() {
        let directory = TestFolder()
        self.directory = directory
        store = HikeStore(root: directory.url)
        let clock = clock
        host = TestHost(store: store)
        there = OtherDevice { clock.now }
        companion = HikeCompanion(wire: there) { clock.now }
        host.companion = companion
        companion.begin(for: host)
    }

    /// Opened in place of the app that was closed.
    private func reopened() async throws -> (TestHost, HikeCompanion) {
        let clock = clock
        let host = TestHost(store: store)
        if let open = store.all().first(where: { $0.endedAt == nil }) { await host.goOn(with: open) }
        let companion = HikeCompanion(wire: there) { clock.now }
        host.companion = companion
        companion.begin(for: host)
        return (host, companion)
    }

    /// - Parameter ago: So long before now, s, with all the fixes up to now.
    private func startHere(
        _ hike: Hike = Self.hike, id: UUID = UUID(), ago: Int = 0
    ) async throws -> HikeSession {
        var recording = HikeRecording(
            id: id, hike: hike, startedAt: clock.now - Double(ago), edition: 1, pace: .rule)
        recording.beginStretch(by: ThisDevice.side, after: 0)
        try store.save(recording)
        try store.save(HikePaper(.hike, HandedHike(hike, recording)), of: id)
        await host.goOn(with: recording)
        let session = try #require(host.session)
        companion.began(session)
        return session
    }

    /// Up the trail with 1.4 m/s: the fix of a second, so many metres beside it.
    private func fix(_ second: Int, aside: Double = 0, ago: Int = 0) -> RawFormat.GPSLine {
        RawFormat.GPSLine(
            ts: begunAt + 1 + Double(second - ago), lat: 45 + Double(second) * 1.4 / 111_195,
            lon: -83.5 + aside / 78_600,
            hacc: 5, spd: 1.4)
    }

    private func walkHere(_ seconds: ClosedRange<Int>, _ host: TestHost? = nil, aside: Double = 0) {
        for second in seconds { (host ?? self.host).places.onUpdate?(PlaceUpdate(line: fix(second, aside: aside))) }
    }
    private func walkThere(_ seconds: ClosedRange<Int>) { for second in seconds { there.take(fix(second)) } }

    /// So long that everything that has to be said is said.
    private func pass(_ seconds: Int, _ companion: HikeCompanion? = nil) async {
        for _ in 0..<seconds {
            clock.pass(1)
            (companion ?? self.companion).tick()
            await there.tick()
        }
    }

    private func saved(_ id: UUID) throws -> HikeCopy { try store.copy(of: #require(store.saved(id))) }

    // MARK: One hike

    @Test func whatIsStartedHereIsSeenThere() async throws {
        let session = try await startHere()
        #expect(there.wakes == 1)
        await pass(2)
        #expect(there.hike?.recording.id == session.id && !there.isRecording)
        walkHere(0...120)
        await pass(31)
        #expect(there.hike?.lines.count == 121)
        #expect(try there.hike?.lines == store.copy(of: session.recording).lines)
        #expect(companion.line == nil && !session.isFollowing && host.places.isOn)
        // Ended there, it is saved on both, the same.
        there.press(.end)
        await pass(3)
        #expect(host.session == nil && host.saved == 1)
        let copy = try saved(session.id)
        #expect(copy.recording.endedAt != nil && there.saved.count == 1)
        #expect(there.saved.first?.lines == copy.lines)
        #expect(there.saved.first?.recording.endedAt == copy.recording.endedAt)
        #expect(store.all().count == 1)
    }

    /// Only the watch has one, and it is shown on the iPhone whichever of them records.
    @Test(arguments: [true, false]) func theHeartRateGoesFromTheWatchToTheIPhone(startsHere: Bool) async throws {
        if startsHere { _ = try await startHere() } else { try there.start(Self.hike) }
        await pass(3)
        let id = try #require(host.session?.id)
        #expect(companion.heart == nil && !companion.hasHeart)
        #if os(watchOS)
            companion.measured(.init(beats: 120, at: clock.now), of: id)
            #expect(companion.heart?.beats == 120)
            await pass(10)
            #expect(there.pair.heart == nil)
            there.look(true)
            await pass(10)
            companion.measured(.init(beats: 128, at: clock.now), of: id)
            await pass(6)
            #expect(there.pair.heart?.beats == 128)
        #else
            // What an iPhone would say of itself is nothing.
            companion.measured(.init(beats: 90, at: clock.now), of: id)
            #expect(companion.heart == nil)
            companion.isWatched(true, id)
            await pass(10)
            there.measure(.init(beats: 128, at: clock.now))
            await pass(6)
            #expect(companion.heart?.beats == 128)
            // Put away, it is forgotten, and none comes any more.
            companion.isWatched(false, id)
            #expect(companion.heart == nil && companion.hasHeart)
            there.measure(.init(beats: 129, at: clock.now))
            await pass(10)
            #expect(companion.heart == nil)
        #endif
        companion.ask(for: .end)
        if host.session?.isFollowing == false { host.perform(.end) }
        await pass(4)
        #expect(host.session == nil && companion.heart == nil && there.pair.heart == nil)
    }

    #if os(watchOS)
        /// Health still has the workout of the last hike when the next one has begun. What that measures is of the last one, and of a
        /// hike that has ended nothing counts any more.
        @Test func aMeasurementIsOfTheHikeOfItsWorkout() async throws {
            let first = try await startHere()
            companion.measured(.init(beats: 120, at: clock.now), of: first.id)
            #expect(companion.heart?.beats == 120)
            first.end()
            companion.measured(.init(beats: 121, at: clock.now), of: first.id)
            #expect(companion.heart == nil)
            host.hasEnded()
            let next = try await startHere()
            companion.measured(.init(beats: 122, at: clock.now), of: first.id)
            #expect(companion.heart == nil && !companion.hasHeart)
            companion.measured(.init(beats: 90, at: clock.now), of: next.id)
            #expect(companion.heart?.beats == 90)
        }

        /// The iPhone was put away while there was no contact, and the watch speaks first when it is back.
        @Test func afterLostContactItIsNotSentUnheard() async throws {
            let session = try await startHere()
            await pass(2)
            there.look(true)
            await pass(2)
            companion.measured(.init(beats: 120, at: clock.now), of: session.id)
            await pass(6)
            #expect(there.pair.heart?.beats == 120)
            there.isReachable = false
            companion.measured(.init(beats: 121, at: clock.now), of: session.id)
            await pass(5)
            // The watch is heard again, but hears nothing yet.
            there.isReachable = true
            there.link = { _ in [] }
            companion.reachabilityChanged()
            companion.measured(.init(beats: 122, at: clock.now), of: session.id)
            await pass(10)
            #expect(there.pair.heart?.beats == 120)
            there.link = { [$0] }
            await pass(10)
            companion.measured(.init(beats: 123, at: clock.now), of: session.id)
            await pass(6)
            #expect(there.pair.heart?.beats == 123)
        }

        /// A word came while the app was opening, and is only read once the contact was lost and is back.
        @Test(arguments: [true, false]) func aLookFromBeforeTheContactWasLostDoesNotCount(isLost: Bool) async throws {
            let session = try await startHere()
            await pass(2)
            there.look(true)
            var words: [Data] = []
            there.link = {
                words.append($0)
                return []
            }
            await pass(3)
            let (word, arrived) = (try #require(words.last), companion.contact)
            if isLost {
                companion.reachabilityChanged()
                companion.reachabilityChanged()
            }
            await companion.hear(word, arrived: arrived)
            companion.measured(.init(beats: 120, at: clock.now), of: session.id)
            await pass(10)
            #expect(there.pair.heart?.beats == (isLost ? nil : 120))
            // A new word that somebody looks counts.
            there.link = { [$0] }
            await pass(25)
            companion.measured(.init(beats: 123, at: clock.now), of: session.id)
            await pass(6)
            #expect(there.pair.heart?.beats == 123)
        }

        /// The same, and what the word asks for makes this device speak at once.
        @Test(arguments: [true, false]) func norDoesOneThatBringsABreak(isLost: Bool) async throws {
            let session = try await startHere()
            await pass(2)
            there.look(true)
            await pass(2)
            companion.measured(.init(beats: 120, at: clock.now), of: session.id)
            await pass(6)
            #expect(there.pair.heart?.beats == 120)
            var words: [Data] = []
            there.link = {
                words.append($0)
                return []
            }
            there.press(.pause)
            await there.talk()
            let (word, arrived) = (try #require(words.last), companion.contact)
            companion.measured(.init(beats: 121, at: clock.now), of: session.id)
            if isLost {
                companion.reachabilityChanged()
                companion.reachabilityChanged()
            }
            await there.talk()
            clock.pass(6)
            companion.measured(.init(beats: 122, at: clock.now), of: session.id)
            let before = there.pair.heart
            await companion.hear(word, arrived: arrived)
            #expect(session.recording.isPaused)
            await there.talk()
            #expect(isLost ? there.pair.heart == before : there.pair.heart?.beats == 122)
        }

        /// A newer word was read before one that had to wait. Then the older one says nothing at all.
        @Test func anOlderWordTakesNothingBack() async throws {
            let session = try await startHere()
            await pass(2)
            there.look(true)
            var words: [Data] = []
            there.link = {
                words.append($0)
                return []
            }
            await pass(3)
            let (old, arrived) = (try #require(words.last), companion.contact)
            companion.reachabilityChanged()
            there.link = { [$0] }
            await pass(25)
            await companion.hear(old, arrived: arrived)
            companion.measured(.init(beats: 120, at: clock.now), of: session.id)
            await pass(6)
            #expect(there.pair.heart?.beats == 120)
        }
    #endif

    @Test func whatIsStartedThereIsSeenHere() async throws {
        try there.start(Self.hike, edition: 7)
        await pass(2)
        let session = try #require(host.session)
        // The edition it was started on goes along. GPS isn't used twice.
        #expect(session.id == there.hike?.recording.id && session.recording.edition == 7)
        #expect(session.isFollowing && !host.places.isOn && session.hike == Self.hike)
        #expect(companion.line == "Recorded on your \(ThisDevice.other)" && !companion.isLineImportant)
        walkThere(0...120)
        await pass(31)
        #expect(abs(session.tracker.distance - 168) < 5)

        // A break, from here.
        session.pause()
        #expect(companion.isWaiting && !session.recording.isPaused)
        await pass(2)
        #expect(!companion.isWaiting && session.recording.isPaused && there.hike?.recording.isPaused == true)
        session.goOn()
        await pass(2)
        #expect(!session.recording.isPaused && there.hike?.recording.isPaused == false)

        // The way back, from both.
        session.lead(back: true)
        await pass(2)
        there.lead(back: false)
        await pass(2)
        #expect(!session.wantsWayBack)
        there.lead(back: true)
        await pass(2)
        #expect(session.wantsWayBack)

        // And its end.
        companion.ask(for: .end)
        await pass(3)
        #expect(host.session == nil && host.saved == 1 && there.hike == nil && there.saved.count == 1)
        #expect(try saved(session.id).lines == there.saved.first?.lines)
    }

    /// Whoever looks at it sees it soon.
    @Test func looksAtWhatIsNew() async throws {
        try there.start(Self.hike)
        await pass(2)
        let session = try #require(host.session)
        // Its page has gone and come again, and the first one goes away slowly.
        let pages = [UUID(), UUID()]
        for page in pages { session.watch(true, by: page) }
        session.watch(false, by: pages[0])
        await pass(1)
        walkThere(0...30)
        await pass(4)
        #expect(abs(session.tracker.distance - 42) < 5)
        // Nobody looks any more.
        session.watch(false, by: pages[1])
        await pass(1)
        walkThere(31...60)
        await pass(4)
        #expect(abs(session.tracker.distance - 42) < 5)
    }

    /// The page of a hike goes away slowly, when the next one is on the screen already. That one is still looked at.
    @Test func thePageOfAnOldHikeSaysNothingOfTheNewOne() async throws {
        host.showsWhatWasSaved = true
        try there.start(Self.hike)
        await pass(2)
        let old = try #require(host.session)
        let pages = [UUID(), UUID()]
        old.watch(true, by: pages[0])
        there.press(.end)
        await pass(3)
        #expect(old.isEnded && host.session?.id == old.id)

        try there.start(Self.hike)
        await pass(2)
        let session = try #require(host.session)
        #expect(session.id != old.id)
        session.watch(true, by: pages[1])
        old.watch(false, by: pages[0])
        await pass(1)
        // It has started later than the first one.
        walkThere(60...90)
        await pass(4)
        #expect(abs(session.tracker.distance - 42) < 5)
        #if !os(watchOS)
            there.measure(.init(beats: 128, at: clock.now))
            await pass(6)
            #expect(companion.heart?.beats == 128)
        #endif
        session.watch(false, by: pages[1])
    }

    /// The hike goes on when the app is opened again, and its page is there before the other device can be talked to.
    @Test func isLookedAtFromBeforeTheLink() async throws {
        _ = try await startHere()
        await pass(2)
        let clock = clock
        let host = TestHost(store: store)
        await host.goOn(with: try #require(store.all().first))
        let (session, page) = (try #require(host.session), UUID())
        session.watch(true, by: page)
        let companion = HikeCompanion(wire: there) { clock.now }
        companion.begin(for: host)
        await pass(3, companion)
        #expect(there.pair.isWatchedThere)
        session.watch(false, by: page)
        await pass(3, companion)
        #expect(!there.pair.isWatchedThere)
    }

    /// A new hike comes in place of one that is over, and nobody has it on the screen.
    @Test func aNewHikeIsNotLookedAtBecauseOfTheOldOne() async throws {
        host.showsWhatWasSaved = true
        try there.start(Self.hike)
        await pass(2)
        let (old, page) = (try #require(host.session), UUID())
        old.watch(true, by: page)
        await pass(2)
        #expect(there.pair.isWatchedThere)
        there.press(.end)
        await pass(3)
        try there.start(Self.hike)
        await pass(2)
        #expect(try #require(host.session).id != old.id)
        old.watch(false, by: page)
        await pass(2)
        #expect(!there.pair.isWatchedThere)
    }

    @Test func whatIsNotKeptIsNotKeptThere() async throws {
        let session = try await startHere()
        walkHere(0...20)
        await pass(2)
        there.press(.drop)
        await pass(3)
        #expect(host.session == nil && store.all().isEmpty && there.hike == nil && there.saved.isEmpty)
        #expect(store.saved(session.id) == nil)
    }

    // MARK: The link

    /// Words are lost, doubled, and come long after others.
    @Test(arguments: [1, 2, 3, 4])
    func nothingIsLostOnABadLink(seed: UInt64) async throws {
        var random = SeededNumbers(seed: seed)
        var late: [Data] = []
        there.link = { word in
            let chance = Int.random(in: 0..<10, using: &random)
            if chance < 3 { return [] }
            if chance < 5 {
                late.append(word)
                return []
            }
            defer { late = [] }
            return chance < 7 ? [word, word] + late : [word] + late.reversed()
        }
        try there.start(Self.hike)
        for part in 0..<20 {
            walkThere(part * 10...part * 10 + 9)
            if part == 8 { there.press(.pause) }
            if part == 9 { there.press(.goOn) }
            await pass(10)
        }
        there.press(.end)
        await pass(90)
        #expect(host.session == nil && store.all().count == 1)
        let there = try #require(there.saved.first)
        let here = try saved(there.recording.id)
        #expect(here.lines == there.lines && here.recording.endedAt == there.recording.endedAt)
        #expect(here.recording.pauses == there.recording.pauses)
    }

    @Test func anOlderAppChangesNothing() async throws {
        there.isOld = true
        let session = try await startHere()
        walkHere(0...60)
        await pass(200)
        #expect(there.heard == 0 && companion.line == nil && !companion.isWaiting && !session.isFollowing)
        // What it may say one day that nobody knows here yet.
        await companion.hear(Data("something new".utf8))
        #expect(host.session === session)
        host.perform(.end)
        #expect(try saved(session.id).lines.count == 61)
    }

    // MARK: Apart

    @Test func goesOnAloneAndIsOneHikeAgain() async throws {
        try there.start(Self.hike)
        await pass(2)
        let session = try #require(host.session)
        walkThere(0...60)
        await pass(31)
        // The other one stays in the car.
        there.isReachable = false
        await pass(40)
        #expect(session.isFollowing)
        await pass(50)
        #expect(!session.isFollowing && host.places.isOn)
        #expect(
            companion.isLineImportant
                && companion.line?.hasPrefix("No contact with your \(ThisDevice.other) since") == true)
        #expect(companion.line?.hasSuffix("Your \(ThisDevice.name) records now.") == true)
        walkHere(150...400)
        // They meet again: this one has walked further.
        there.isReachable = true
        companion.reachabilityChanged()
        await pass(90)
        #expect(!session.isFollowing && !there.isRecording && companion.line == nil)
        #expect(there.hike?.lines.count == 61 + 251)
        host.perform(.end)
        await pass(3)
        #expect(try there.saved.count == 1 && there.saved.first?.lines == saved(session.id).lines)
        #expect(store.all().count == 1 && abs((store.all().first?.distance ?? 0) - 560) < 15)
    }

    /// The hiker ends it here, while nobody hears that there.
    @Test func endsWithoutContact() async throws {
        try there.start(Self.hike)
        await pass(2)
        let session = try #require(host.session)
        walkThere(0...200)
        await pass(31)
        there.isReachable = false
        companion.ask(for: .end)
        #expect(companion.isWaiting)
        await pass(8)
        #expect(host.session == nil && store.saved(session.id)?.endedAt != nil)
        // Nobody has walked on there, so it ends there as well.
        there.isReachable = true
        companion.reachabilityChanged()
        await pass(90)
        #expect(there.hike == nil && there.question == nil && there.saved.count == 1)
        #expect(store.all().count == 1)
    }

    /// The hiker says after a long silence that the hike is over, but not when. If it was ended on the other device, that knows.
    @Test func whenItWasOverIsOnlyAGuess() async throws {
        try there.start(Self.hike)
        await pass(2)
        let session = try #require(host.session)
        walkThere(0...120)
        await pass(31)
        there.isReachable = false
        session.keepAll()
        #expect(session.endWhereLastHeard() && session.isSaved)
        let copy = try saved(session.id)
        #expect(copy.lines.count == 121 && copy.recording.endedAt == copy.lines.last?.ts)
        #expect(copy.recording.isEndGuessed == true)
        // What the hiker ends themselves is none.
        host.hasEnded()
        let next = try await startHere()
        #expect(next.end() && next.recording.isEndGuessed == nil)
    }

    /// The iPhone goes on by itself without a place of its own yet, and hears that the hike was only closed on the watch.
    @Test(.enabled(if: ThisDevice.side == .phone)) func anEndThatIsOnlyAGuessStaysOne() async throws {
        try there.start(Self.hike)
        await pass(2)
        let session = try #require(host.session)
        walkThere(0...120)
        await pass(31)
        let all = try #require(there.hike)
        there.isReachable = false
        await pass(90)
        #expect(!session.isFollowing && !session.isEnded)
        let directory = TestFolder()
        defer { directory.remove() }
        let watch = HikeStore(root: directory.url)
        try watch.take(all)
        _ = await companion.hear(try watch.parcel(of: watch.close(all.recording)))
        #expect(session.isEnded && session.isSaved && host.saved == 1)
        let copy = try saved(session.id)
        #expect(copy.lines == all.lines && copy.recording.endedAt == all.lines.last?.ts)
        #expect(copy.recording.isEndGuessed == true)
    }

    /// An end that comes much later never ends a hike somebody is still walking with.
    @Test func asksBeforeALateEnd() async throws {
        let session = try await startHere()
        walkHere(0...60)
        await pass(31)
        there.isReachable = false
        there.press(.end)
        await there.tick()
        walkHere(61...400)
        await pass(10)
        there.isReachable = true
        companion.reachabilityChanged()
        await pass(40)
        #expect(host.session === session && !session.isEnded)
        #expect(companion.lateEnd != nil)
        companion.answer(keeps: true)
        await pass(40)
        #expect(host.session === session && companion.lateEnd == nil)
        #expect(there.hike?.recording.id == session.id && there.hike?.lines.count == 401)
    }

    // MARK: Closed in the middle

    @Test func isOpenedAgainWhileTheOtherRecords() async throws {
        try there.start(Self.hike)
        await pass(2)
        walkThere(0...60)
        await pass(31)
        host.session?.keepAll()
        // Closed, and meanwhile the hike goes on.
        there.app = nil
        walkThere(61...200)
        let (host, companion) = try await reopened()
        #expect(host.session?.isFollowing == true && !host.places.isOn)
        await pass(35, companion)
        host.session?.keepAll()
        #expect(try store.copy(of: #require(host.session).recording).lines == there.hike?.lines)
        #expect(companion.line == "Recorded on your \(ThisDevice.other)")
    }

    @Test func isOpenedAgainWhileItRecords() async throws {
        let session = try await startHere()
        walkHere(0...60)
        await pass(31)
        walkHere(61...70)
        session.keepAll()
        session.flush()
        let (host, companion) = try await reopened()
        #expect(host.session?.isFollowing == false && host.places.isOn)
        walkHere(80...200, host)
        await pass(35, companion)
        host.session?.keepAll()
        #expect(there.hike?.lines.count == 71 + 121)
        #expect(try there.hike?.lines == store.copy(of: #require(host.session).recording).lines)
    }

    @Test func theOtherIsOpenedAgain() async throws {
        let session = try await startHere()
        walkHere(0...60)
        await pass(31)
        there.restart()
        walkHere(61...120)
        await pass(45)
        #expect(there.hike?.lines.count == 121 && !there.isRecording && !session.isFollowing)
    }

    // MARK: No room left

    /// Whatever is written, there is no room for it. What is there already can be read, and removed.
    private func isFull(_ isFull: Bool, _ hike: UUID) throws {
        let folders = [store.root, store.root.appending(path: hike.uuidString)]
        for folder in folders {
            try FileManager.default.setAttributes(
                [.posixPermissions: isFull ? 0o500 : 0o700], ofItemAtPath: folder.path)
        }
        let file = store.root.appending(path: "\(hike.uuidString)/gps.ndjson.gz")
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.setAttributes(
                [.posixPermissions: isFull ? 0o400 : 0o600], ofItemAtPath: file.path)
        }
    }

    /// Both have recorded alone, and the way of the other one counts. On a full device it can't be put in place. Then this one goes on
    /// with its own, says nothing else, and never writes parts of two ways into one file.
    @Test func neverMixesTwoWaysOnAFullDevice() async throws {
        let session = try await startHere()
        walkHere(0...60)
        await pass(31)
        there.isReachable = false
        await pass(90)
        #expect(there.isRecording)
        // This one stays in the car.
        walkHere(150...155)
        walkThere(150...400)
        session.keepAll()
        let mine = try store.copy(of: session.recording)
        try isFull(true, session.id)
        there.isReachable = true
        companion.reachabilityChanged()
        await pass(40)
        #expect(!session.isFollowing && host.places.isOn && there.isRecording)
        #expect(host.said.count == 1 && host.said.first?.hasPrefix("Couldn’t save the hike from your") == true)
        walkThere(401...420)
        await pass(10)
        #expect(try store.copy(of: #require(store.saved(session.id))).lines == mine.lines)
        // With room again there is one hike.
        try isFull(false, session.id)
        await pass(70)
        #expect(session.isFollowing && !host.places.isOn && !session.isEnded)
        there.press(.end)
        await pass(5)
        #expect(try saved(session.id).lines == there.saved.first?.lines && there.saved.first?.lines.count == 61 + 271)
        #expect(host.saved == 1 && store.all().count == 1 && host.said.count == 1)
    }

    /// What was recorded here is only put aside once all of it is on the disk, also when there is room again a moment later. Else
    /// the last of it would be in neither way.
    @Test func putsAllOfItsOwnWayAside() async throws {
        let session = try await startHere()
        walkHere(0...60)
        session.keepAll()
        let file = store.root.appending(path: "\(session.id.uuidString)/gps.ndjson.gz").path
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file)
        walkHere(61...65)
        var recording = session.recording
        recording.beginStretch(by: ThisDevice.side.other, after: 31)
        let theirs = HikeCopy(recording, lines: (0...200).map { fix($0, aside: $0 > 30 ? 20 : 0) })
        let taking = Task { try await session.take(theirs) }
        await Task.yield()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        await #expect(throws: CocoaError.self) { try await taking.value }
        #expect(!session.isFollowing && host.places.isOn)
        session.keepAll()
        #expect(try store.copy(of: session.recording).lines == (0...65).map { fix($0) })
        // Now it can be done.
        try await session.take(theirs)
        #expect(session.isFollowing && !host.places.isOn)
        #expect(try store.copy(of: session.recording).lines == theirs.lines)
    }

    /// It ended on the other device out of reach, and the next one began there. This one had no room for the end of the first, and only
    /// shows the second. The file of the first finishes it all the same.
    @Test func theFileOfTheLastHikeFinishesIt() async throws {
        try there.start(Self.hike)
        await pass(3)
        let first = try #require(host.session)
        walkThere(0...60)
        await pass(3)
        there.isReachable = false
        walkThere(61...90)
        there.press(.end)
        try there.start(Self.hike)
        try isFull(true, first.id)
        there.isReachable = true
        companion.reachabilityChanged()
        await pass(3)
        #expect(host.session?.id != first.id && store.saved(first.id)?.endedAt == nil)
        try isFull(false, first.id)
        await pass(70)
        let second = try #require(host.session)
        #expect(second.id == there.hike?.recording.id)
        // As the watch app sends it. On the iPhone `AppModel` does the rest.
        let all = try #require(there.saved.first)
        let directory = TestFolder()
        defer { directory.remove() }
        let watch = HikeStore(root: directory.url)
        try watch.take(all)
        let parcel = try watch.parcel(of: all.recording)
        #expect(try !store.receive(parcel))
        let isOpen = await companion.hear(parcel)
        #expect(try !isOpen && store.receive(parcel, isOpen: isOpen))
        #expect(try saved(first.id).lines == all.lines && store.saved(first.id)?.endedAt != nil)
        #expect(host.session === second && !second.isEnded)
    }

    /// It ended on the other device, and this one has no room for the last of it. So it isn't over here yet.
    @Test func isOnlyOverOnceItIsSaved() async throws {
        try there.start(Self.hike)
        await pass(2)
        let session = try #require(host.session)
        walkThere(0...60)
        await pass(31)
        session.keepAll()
        try isFull(true, session.id)
        walkThere(61...90)
        there.press(.end)
        await pass(5)
        #expect(host.session === session && !session.isEnded && host.saved == 0 && session.saveProblem != nil)
        try isFull(false, session.id)
        await pass(60)
        #expect(host.session == nil && host.saved == 1)
        #expect(try saved(session.id).lines == there.saved.first?.lines && there.saved.first?.lines.count == 91)
    }

    /// Without contact, and with no room to note that this device records now. Its fixes never stand under the name of the other one.
    @Test func neverWritesUnderTheNameOfTheOther() async throws {
        try there.start(Self.hike)
        await pass(2)
        let session = try #require(host.session)
        walkThere(0...60)
        await pass(31)
        session.keepAll()
        let info = store.root.appending(path: session.id.uuidString)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: info.path)
        there.isReachable = false
        await pass(90)
        #expect(!session.isFollowing)
        walkHere(150...170)
        session.keepAll()
        #expect(try store.copy(of: #require(store.saved(session.id))).lines.count == 61)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: info.path)
        session.keepAll()
        let copy = try store.copy(of: #require(store.saved(session.id)))
        #expect(copy.lines.count == 61 + 21 && copy.recording.writer == ThisDevice.side)
        host.perform(.end)
    }

    // MARK: Two hikes

    /// The app stays open after a hike.
    @Test(arguments: [true, false]) func theNextHikeIsOneOfItsOwn(isStillShown: Bool) async throws {
        host.showsWhatWasSaved = isStillShown
        let first = try await startHere()
        walkHere(0...120)
        await pass(31)
        host.perform(.end)
        await pass(5)
        let last = try saved(first.id)
        #expect((host.session != nil) == isStillShown)
        try there.start(Self.hike)
        await pass(3)
        let session = try #require(host.session)
        #expect(session.id != first.id && session.isFollowing && !session.isEnded)
        walkThere(200...300)
        there.press(.end)
        await pass(5)
        #expect(try saved(first.id).lines == last.lines && saved(session.id).lines.count == 101)
        #expect(store.all().count == 2)
    }

    /// Ended here, and what was saved is still on the screen. But the hiker has walked on with the other one, and says so there.
    @Test func goesOnAfterItWasEndedHere() async throws {
        host.showsWhatWasSaved = true
        let ended = try await startHere()
        walkHere(0...60)
        await pass(31)
        there.isReachable = false
        await pass(90)
        #expect(there.isRecording)
        host.perform(.end)
        #expect(ended.isEnded && ended.isSaved)
        walkThere(200...400)
        there.isReachable = true
        companion.reachabilityChanged()
        await pass(40)
        #expect(there.question != nil)
        there.keep()
        await pass(40)
        let session = try #require(host.session)
        #expect(session.id == ended.id && !session.isEnded && !session.isSaved && session.isFollowing)
        #expect(store.saved(session.id)?.endedAt == nil)
        walkThere(401...450)
        await pass(31)
        #expect(abs(session.tracker.distance - 450 * 1.4) < 15)
        // Without contact it can still go on by itself.
        there.isReachable = false
        await pass(90)
        #expect(!session.isFollowing && host.places.isOn)
        walkHere(550...600)
        host.perform(.end)
        #expect(try saved(session.id).lines.count == 61 + 201 + 50 + 51 && store.all().count == 1)
    }

    @Test func aSecondOneIsNotMixedIn() async throws {
        try there.start(Self.hike)
        walkThere(0...300)
        // Out of reach while this one starts.
        there.isReachable = false
        await pass(1)
        let session = try await startHere()
        there.isReachable = true
        companion.reachabilityChanged()
        await pass(4)
        #expect(host.session?.id == there.hike?.recording.id && host.session?.id != session.id)
        #expect(host.said == ["A hike is already under way on your \(ThisDevice.other). Here it is."])
        #expect(store.saved(session.id) == nil && store.all().count == 1)
    }

    // MARK: Warnings

    /// Off the trail, with this device recording and the other one well.
    @Test(arguments: [true, false])
    func aWarningReachesTheHiker(isToldThere: Bool) async throws {
        let session = try await startHere()
        walkHere(0...120)
        await pass(3)
        #expect(host.announced == 0)
        if isToldThere {
            // The other app finds it in the same places.
            for (event, time) in warnings(asideFrom: 121, to: 180) { there.tell(event, at: time) }
        }
        walkHere(121...180, aside: 90)
        let isOff = if case .offTrail = session.guidance.now { true } else { false }
        #expect(isOff)
        await there.tick()
        try await Task.sleep(for: .seconds(1))
        if ThisDevice.side == .phone {
            #expect(host.announced == 0)
            clock.pass(6)
            try await Task.sleep(for: .seconds(1))
            #expect(host.announced == (isToldThere ? 0 : 1))
        } else {
            #expect(host.announced == 1)
        }
    }

    /// It only says so once the hiker has really got the warning.
    @Test(.enabled(if: ThisDevice.side == .watch)) func aWarningIsOnlyToldOnceItIsGiven() async throws {
        host.givesWarnings = false
        _ = try await startHere()
        walkHere(0...120)
        await pass(3)
        walkHere(121...180, aside: 90)
        await there.tick()
        let (what, time) = try #require(warnings(asideFrom: 121, to: 180).first)
        #expect(host.announced == 1 && !there.pair.hasTold(what, at: time, within: 10))
        for given in host.ungiven { given() }
        await there.tick()
        #expect(there.pair.hasTold(what, at: time, within: 10))
    }

    // MARK: Turns

    /// 170 m up it turns off to the right, and another trail goes on.
    private static let withTurn = {
        var hike = Self.hike
        let corner = Coordinate(latitude: 45 + 170 / 111_195, longitude: -83.5)
        hike.lines = [[Self.line[0], corner, Coordinate(latitude: corner.latitude, longitude: -83.49)]]
        hike.route = Route(name: "Mine", savedAt: 0, line: hike.lines[0])
        return hike
    }()

    private func startWithTurn(ago: Int = 0) async throws -> HikeSession {
        let session = try await startHere(Self.withTurn, ago: ago)
        #expect(Self.withTurn.course != nil)
        try await findTurns(for: session)
        return session
    }

    private func findTurns(for session: HikeSession) async throws {
        var other = Self.hike
        other.id = "other"
        let all = [Self.withTurn, other]
        session.findTurns = { course, closed in Turns(along: course, among: all, closed: closed) }
        try await Task.sleep(for: .milliseconds(200))
    }

    /// Only one of the two devices taps, also while somebody looks at the iPhone: there it is on the screen anyway.
    @Test(arguments: [true, false], [true, false])
    func aTurnIsToldOnce(isToldThere: Bool, isSeen: Bool) async throws {
        let session = try await startWithTurn()
        if isSeen { session.watch(true, by: UUID()) }
        walkHere(0...60)
        await pass(3)
        #expect(host.turns.isEmpty)
        // It was told that this is the trail a moment ago, as fast as this test walks.
        session.quietBeforeTurn = 0
        if isToldThere { there.tell("turn", at: fix(100).ts) }
        walkHere(61...105)
        await there.tick()
        try await Task.sleep(for: .seconds(1))
        if ThisDevice.side == .phone {
            #expect(host.turns.isEmpty)
            clock.pass(6)
            try await Task.sleep(for: .seconds(1))
        }
        #expect(host.turns.count == (ThisDevice.side == .phone && isToldThere ? 0 : 1))
        #expect(host.turns.allSatisfy { $0.hasPrefix("Right in ") } && session.guidance.turn?.way == .right)
        walkHere(106...115)
        #expect(host.turns.count <= 1 && host.announced == 0)
    }

    /// Fixes that are too poor say that nobody knows where the hiker is by now, though the last good one was close to the turn.
    @Test func aTurnGoesWithTheLastGoodFix() async throws {
        there.isReachable = false
        let session = try await startWithTurn()
        session.quietBeforeTurn = 0
        session.watch(true, by: UUID())
        walkHere(0...80)
        #expect(session.guidance.turn?.way == .right)
        for second in 81...100 {
            var poor = fix(second)
            poor.hacc = 60
            host.places.onUpdate?(PlaceUpdate(line: poor))
            #expect(session.guidance.turn == nil)
        }
        #expect(host.turns.isEmpty)
        walkHere(101...102)
        #expect(session.guidance.turn?.way == .right && host.turns.count == 1)
    }

    /// The iPhone looks for the word of the watch only now and then, and it can come right before the end.
    @Test func theWatchSaysItJustInTime() async throws {
        let session = try await startWithTurn()
        session.watch(true, by: UUID())
        walkHere(0...60)
        await pass(3)
        session.quietBeforeTurn = 0
        walkHere(61...105)
        try await Task.sleep(for: .milliseconds(50))
        clock.pass(6)
        there.tell("turn", at: fix(100).ts)
        await there.talk()
        try await Task.sleep(for: .seconds(1))
        #expect(host.turns.count == (ThisDevice.side == .phone ? 0 : 1))
    }

    /// No fix comes any more while the hiker walks on. The watch looks at the time only every few seconds.
    @Test func aTurnGoesInTimeWithoutFixes() async throws {
        there.isReachable = false
        let session = try await startWithTurn(ago: 120)
        session.watch(true, by: UUID())
        let last = Date.now.timeIntervalSince1970 - 7
        for second in 0...80 {
            var line = fix(second)
            line.ts = last - Double(80 - second)
            host.places.onUpdate?(PlaceUpdate(line: line))
        }
        #expect(session.guidance.turn?.way == .right)
        try await Task.sleep(for: .seconds(1.5))
        #expect(session.guidance.turn == nil)
    }

    /// The app was closed right after it had told of the turn.
    @Test(arguments: [(true, false), (true, true), (false, false)])
    func aTurnIsNotToldAgainWhenTheHikeGoesOn(wasDue: Bool, isResting: Bool) async throws {
        there.isReachable = false
        let session = try await startWithTurn(ago: 120)
        session.quietBeforeTurn = 0
        // All of it a moment ago, as nobody goes on before that.
        let end = wasDue ? 105 : 70
        var last = end
        for second in 0...end {
            host.places.onUpdate?(PlaceUpdate(line: fix(second, ago: end + 2)))
            // Right where it was told, which is earlier than for somebody who stands.
            if isResting, host.turns.count == 1 {
                last = second
                break
            }
        }
        #expect(host.turns.count == (wasDue ? 1 : 0))
        if isResting {
            for second in 1...3 {
                var still = fix(last, ago: end + 2)
                still.ts += Double(second) / 4
                still.spd = 0
                host.places.onUpdate?(PlaceUpdate(line: still))
            }
        }
        session.keepAll()
        let (host, companion) = try await reopened()
        let again = try #require(host.session)
        #expect(again.id == session.id && again.tracker.lastFix != nil)
        again.quietBeforeTurn = 0
        try await findTurns(for: again)
        again.watch(true, by: UUID())
        for second in last + 1...112 { host.places.onUpdate?(PlaceUpdate(line: fix(second, ago: end + 2))) }
        #expect(again.guidance.turn?.way == .right)
        #expect(host.turns.count == (wasDue ? 0 : 1))
        withExtendedLifetime(companion) {}
    }

    /// Something else turned out to be closed right after it was told, so the turns are worked out again.
    @Test func aTurnIsNotToldAgainAfterAClosure() async throws {
        there.isReachable = false
        let session = try await startWithTurn()
        session.quietBeforeTurn = 0
        walkHere(0...105)
        #expect(host.turns.count == 1)
        let far = [Coordinate(latitude: 45.04, longitude: -83.5), Coordinate(latitude: 45.05, longitude: -83.5)]
        await session.learn(LaterClosures(edition: 5, parts: [far]))
        try await Task.sleep(for: .milliseconds(200))
        walkHere(106...112)
        #expect(session.guidance.turn?.way == .right && host.turns.count == 1)
    }

    /// The other device has just warned of something this one knows nothing of, such as its battery. The iPhone says so when it begins
    /// to wait for the watch.
    @Test func aTurnNeverComesRightAfterAWarningOfTheOther() async throws {
        let session = try await startWithTurn()
        walkHere(0...80)
        await pass(3)
        session.quietBeforeTurn = 0
        there.tell("battery", at: clock.now)
        await there.tick()
        walkHere(81...105)
        await there.tick()
        try await Task.sleep(for: .milliseconds(500))
        clock.pass(6)
        try await Task.sleep(for: .milliseconds(500))
        #expect(session.guidance.turn?.way == .right && host.turns.isEmpty && session.mayTellTurnIn > 5)
    }

    @Test func anOldWarningOfTheOtherKeepsNoTurnBack() async throws {
        let session = try await startWithTurn()
        walkHere(0...80)
        await pass(3)
        session.quietBeforeTurn = 0
        there.tell("battery", at: clock.now - 300)
        await there.tick()
        #expect(session.mayTellTurnIn == 0)
        // Nor does another turn.
        there.tell(HikeWord.Told.turn, at: clock.now)
        await there.tick()
        #expect(session.mayTellTurnIn == 0)
    }

    /// The watch has to know of a warning before the iPhone gives it, or a turn could come at the same moment.
    @Test(.enabled(if: ThisDevice.side == .phone)) func theWatchHearsOfAWarningBeforeItIsGiven() async throws {
        _ = try await startHere()
        walkHere(0...120)
        await pass(3)
        walkHere(121...180, aside: 90)
        await there.tick()
        #expect(host.announced == 0 && there.pair.toldThere.contains { $0.what == "offTrail" })
        clock.pass(6)
        try await until { host.announced == 1 }
        #expect(host.session.map { $0.mayTellTurnIn > 5 } == true)
    }

    /// A hand is as seen from the way the walk comes to the turn. Who stands there and faces elsewhere sees "Look at the map".
    @Test func whoStandsAndFacesElsewhereLooksAtTheMap() async throws {
        there.isReachable = false
        let session = try await startWithTurn()
        let compass = MadeUpCompass()
        session.compass = compass
        session.watch(true, by: UUID())
        walkHere(0...110)
        #expect(session.guidance.turn?.way == .right && session.lastFacing == session.facing)
        // Walking, the compass says nothing.
        compass.turn(to: 180)
        #expect(session.guidance.turn?.way == .right)
        for second in 111...130 {
            var still = fix(110)
            (still.ts, still.spd) = (fix(second).ts, 0)
            host.places.onUpdate?(PlaceUpdate(line: still))
        }
        #expect(session.guidance.turn?.way == .look && session.facing == 180)
        compass.turn(to: 5)
        #expect(session.guidance.turn?.way == .right)
        // What a compass once knew counts until it knows better, and so the map stays turned that way.
        compass.turn(to: 100)
        compass.turn(to: nil)
        #expect(session.facing == nil && session.lastFacing == 100 && session.guidance.turn?.way == .look)
    }

    /// A warning just before it has the wrist for itself, and the turn is still told after that, if there is time.
    @Test func aTurnNeverComesWithAWarning() async throws {
        there.isReachable = false
        let session = try await startWithTurn()
        session.quietBeforeTurn = 0
        walkHere(0...40)
        session.quietBeforeTurn = 10
        // Off the trail and back on it.
        walkHere(41...70, aside: 60)
        #expect(host.announced == 1)
        walkHere(71...105)
        #expect(session.guidance.turn?.way == .right, "The screen says it")
        #expect(host.turns.isEmpty)
    }

    @Test func turnedOffItIsOnlyOnTheScreen() async throws {
        there.isReachable = false
        let session = try await startWithTurn()
        // Nothing waits from here on, so no other test runs with this choice.
        let before = WarningChoices.choice.value
        defer { WarningChoices.choice.value = before }
        WarningChoices.choice.value.turns = false
        session.quietBeforeTurn = 0
        walkHere(0...110)
        #expect(session.guidance.turn?.way == .right && host.turns.isEmpty)
    }

    // MARK: Closed since the hike began

    /// From 420 m to 640 m up the trail.
    private static let closed = [
        Coordinate(latitude: 45 + 420 / 111_195, longitude: -83.5),
        Coordinate(latitude: 45 + 640 / 111_195, longitude: -83.5),
    ]
    private static let later = LaterClosures(edition: 5, parts: [closed])

    /// The other device has newer trails, and this one hears of it on either side of the hike: as the one that records, and as the
    /// one that follows.
    @Test(arguments: [true, false]) func aClosureThatOnlyTheOtherKnowsIsToldHere(startsHere: Bool) async throws {
        if startsHere { _ = try await startHere() } else { try there.start(Self.hike, edition: 1) }
        await pass(3)
        let session = try #require(host.session)
        #expect(session.isFollowing != startsHere && session.hike == Self.hike)
        there.know(Self.later)
        await pass(3)
        try await until { session.closures != nil }
        #expect(session.closures == Self.later && session.hike.access.status == .partlyClosed)
        #expect(session.hike.lines(.closed).count == 1 && session.ahead == nil && host.closed.isEmpty)

        for from in stride(from: 0, to: 283, by: 30) {
            let seconds = from...min(from + 29, 282)
            if startsHere { walkHere(seconds) } else { walkThere(seconds) }
            await pass(30)
        }
        await pass(4)
        #expect(session.tracker.closedNearby != nil)
        clock.pass(6)
        try await until { !host.closed.isEmpty }
        #expect(host.closed == ["Closed part ahead"])
        #expect(session.tracker.distance > 380)

        // What the hike began with stays as it was, for the other one and for the end.
        #expect(try store.paper(of: session.id)?.value(HandedHike.self).hike.sections.isEmpty == true)
        #expect(store.learned(of: session.id).map(\.closures) == [Self.later])
        companion.ask(for: .end)
        if session.isFollowing == false, !session.isEnded { host.perform(.end) }
        await pass(4)
        let copy = try saved(session.id)
        #expect(copy.recording.distance == HikeStore.replay(copy.lines.map(\.fix), of: copy.recording).distance)
        #expect(store.learned(of: session.id).isEmpty)
    }

    /// This one has newer trails, and both have to know.
    @Test(arguments: [true, false]) func aClosureThatOnlyTheseTrailsKnowGoesToTheOther(isWhole: Bool) async throws {
        let id = "norway-ridge-pathway"
        let published = try TestEdition(
            daysOldInApp: 10, closedSince: isWhole ? [id] : [], closedSomewhereSince: isWhole ? [] : [id])
        defer { published.remove() }
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        func edition(_ folder: URL) async throws -> Edition {
            let root = published.folder.deletingLastPathComponent().appending(
                path: UUID().uuidString, directoryHint: .isDirectory)
            #if os(watchOS)
                return try await Library.onWatch(root: root, bundle: folder, key: key).open(isHiking: false)
            #else
                return try await Library.forTests(root: root, bundle: folder, from: folder, key: key).open(
                    isHiking: false)
            #endif
        }
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let hike = try #require(try await old.hike(id))
        host.trails = new
        try there.start(hike, edition: old.number)
        await pass(3)
        let session = try #require(host.session)
        try await until { session.closures != nil }
        #expect(session.hike.access.status == (isWhole ? .closed : .partlyClosed))
        #expect(session.hike.hasUnplacedClosure != isWhole && (session.closureProblem == nil) == isWhole)
        // Nothing to come near to, so it is told right away, and only once.
        await pass(3)
        clock.pass(6)
        try await until { !host.closed.isEmpty }
        await pass(20)
        #expect(host.closed == [isWhole ? "This trail is closed" : "Partly closed"])
        #expect(there.closures == session.closures)

        // Older trails than those of the hike say nothing of it.
        there.press(.end)
        await pass(3)
        host.trails = old
        try there.start(try #require(try await new.hike(id)), edition: new.number + 1)
        await pass(3)
        try await Task.sleep(for: .milliseconds(300))
        #expect(host.session?.closures == nil && host.session?.id != session.id)
    }

    /// The app is closed in the middle of the hike. What was closed since it began is on the disk, and isn't told again.
    @Test func whatIsLaterClosedIsKnownAfterACrash() async throws {
        let session = try await startHere()
        await pass(3)
        there.know(Self.later)
        await pass(3)
        try await until { session.closures != nil }
        walkHere(0...275)
        clock.pass(6)
        try await until { !host.closed.isEmpty }
        session.keepAll()
        there.isReachable = false
        let (again, companion) = try await reopened()
        let next = try #require(again.session)
        #expect(next !== session && next.closures == Self.later && next.hike == session.hike)
        #expect(next.tracker.distance == session.tracker.distance && next.tracker.path == session.tracker.path)
        // The replay has warned already, and the hiker hasn't moved.
        walkHere(276...280, again)
        await pass(8, companion)
        #expect(again.closed.count <= 1)
    }

    /// Heard of in a break right beside it, and the app is closed before the hike goes on. It is told then, as without that, and once.
    @Test(arguments: [true, false]) func whatIsClosedDuringABreakIsStillToldAfterACrash(crashes: Bool) async throws {
        // A crash in a hike that is as old as its fixes.
        let ago = 290
        let session = try await startHere(ago: ago)
        for second in 0..<285 { host.places.onUpdate?(PlaceUpdate(line: fix(second, ago: ago))) }
        await pass(3)
        host.perform(.pause)
        there.know(Self.later)
        await pass(3)
        try await until { session.closures != nil }
        #expect(host.closed.isEmpty && session.tracker.closedNearby != nil)
        session.keepAll()
        var (host, companion) = (host, companion)
        if crashes {
            there.isReachable = false
            (host, companion) = try await reopened()
            #expect(host.session !== session && host.session?.closures == Self.later)
        }
        host.perform(.goOn)
        for second in 285..<290 { host.places.onUpdate?(PlaceUpdate(line: fix(second, ago: ago - 10))) }
        await pass(8, companion)
        try await until { !host.closed.isEmpty }
        // Nobody knows which way they go on.
        #expect(host.closed == ["Closed part nearby"])
    }

    /// Not all closures fitted in a word. So nobody is led along the hiker's own route, and nothing says that one is on it. They are
    /// told so, also when a trail around it had a part like that before the hike.
    @Test(arguments: [false, true])
    func aClosureThatMayNotBeOnTheRouteIsNotSaidToBe(hadOneAround: Bool) async throws {
        var hike = Self.hike
        hike.route = Route(name: "Mine", savedAt: 0, line: Self.line)
        if hadOneAround { (hike.access.status, hike.access.isPlaced) = (.partlyClosed, false) }
        #expect(hike.hasUnplacedClosure == hadOneAround)
        let session = try await startHere(hike)
        await pass(3)
        #expect(session.ahead != nil && session.routeProblem == nil && session.closureProblem == nil)
        #expect(host.closed.isEmpty)
        there.know(LaterClosures(edition: 5, isUnplaced: true))
        await pass(3)
        try await until { !host.closed.isEmpty }
        #expect(host.closed == ["Partly closed"])
        #expect(session.hike.route == nil && session.ahead == nil)
        #expect(session.closureProblem == Warning.unplaced && session.routeProblem == nil)
        // This one is.
        var onIt = LaterClosures(edition: 6, isUnplaced: true)
        onIt.blocksRoute = true
        there.know(onIt)
        await pass(3)
        try await until { session.closures?.edition == 6 }
        #expect(session.closureProblem != nil && session.routeProblem != nil)
    }

    /// A part that nobody can place has been told, and then trails that are newer still have all of it closed.
    @Test func allOfItClosedIsToldAfterAPartOfIt() async throws {
        let session = try await startHere()
        await pass(3)
        there.know(LaterClosures(edition: 5, isUnplaced: true))
        await pass(3)
        try await until { host.closed == ["Partly closed"] }
        // No news in it.
        there.know(LaterClosures(edition: 6, isUnplaced: true))
        await pass(3)
        try await until { session.closures?.edition == 6 }
        there.know(LaterClosures(edition: 7, isAll: true))
        await pass(3)
        try await until { session.hike.access.status == .closed }
        clock.pass(6)
        try await until { host.closed.count > 1 }
        #expect(host.closed == ["Partly closed", "This trail is closed"])
    }

    /// Without the other device it is ended here, whatever was learned before the app was closed.
    @Test(arguments: [false, true]) func aHikeFromThereEndsHereAfterACrash(hasLearned: Bool) async throws {
        try there.start(Self.hike, edition: 1)
        await pass(3)
        walkThere(0...60)
        await pass(4)
        if hasLearned {
            there.know(Self.later)
            await pass(3)
            try await until { host.session?.closures != nil }
        }
        there.press(.pause)
        await pass(4)
        #expect(host.session?.recording.isPaused == true)
        there.isReachable = false
        let (again, companion) = try await reopened()
        #expect(again.session?.isFollowing == true && (again.session?.closures != nil) == hasLearned)
        await pass(5, companion)
        companion.ask(for: .end)
        await pass(8, companion)
        try await until { again.saved == 1 }
    }

    private func until(_ isDone: () -> Bool) async throws {
        for _ in 0..<100 where !isDone() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(isDone())
    }

    /// What a tracker on the other device says of the same places.
    private func warnings(asideFrom first: Int, to last: Int) -> [(String, Double)] {
        var tracker = HikeTracker(graph: TrailGraph(hike: Self.hike), startedAt: begunAt, course: Self.hike.course)
        for second in 0..<first { tracker.ingest(fix(second).fix) }
        return (first...last).flatMap { second in
            tracker.ingest(fix(second, aside: 90).fix).map { ("\($0)", fix(second).ts) }
        }
    }
}

/// The link of the system, as far as one device alone can try it.
@MainActor
struct WireTests {
    private static var wire: any HikeWire {
        #if os(watchOS)
            PhoneWire()
        #else
            WatchWire()
        #endif
    }
    private static var isOtherAway: Bool { !wire.isReachable }

    /// The system says so on a queue of its own. That once ended the app whenever the other device was away. A simulator that is paired
    /// can have the other one near, and then no word is lost.
    @Test(.enabled("The other device is away") { await WireTests.isOtherAway })
    func aLostWordDoesNoHarm() async throws {
        Self.wire.send(Data([1]))
        try await Task.sleep(for: .seconds(2))
    }
}

private struct SeededNumbers: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
