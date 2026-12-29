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

    init(store: HikeStore) { self.store = store }

    func follow(_ copy: HikeCopy, on handed: HandedHike) async {
        session = try? await HikeSession.follow(copy, on: handed, store: store, places: places)
    }
    func perform(_ kind: HikeWord.Order.Kind) {
        switch kind {
        case .pause: session?.pause()
        case .goOn: session?.goOn()
        case .end: if session?.end() == true { hasEnded() }
        case .drop:
            leave(isDeleted: true)
            companion?.dropped()
        }
    }
    func end(at end: HikeTracker.End, fixes: Int) { if session?.end(at: end, fixes: fixes) == true { hasEnded() } }
    func hasEnded() { (session, saved) = (nil, saved + 1) }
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
    func announce(_ warning: Warning) -> Bool {
        if warning.event == .offTrail { announced += 1 }
        return true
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
    private let store = HikeStore(
        root: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    private let host: TestHost
    private let there: OtherDevice
    private let companion: HikeCompanion
    private let begunAt = Date.now.timeIntervalSince1970

    init() {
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

    private func startHere(id: UUID = UUID()) async throws -> HikeSession {
        var recording = HikeRecording(id: id, hike: Self.hike, startedAt: clock.now, edition: 1, pace: .rule)
        recording.beginStretch(by: ThisDevice.side, after: 0)
        try store.save(recording)
        try store.save(HikePaper(.hike, HandedHike(Self.hike, recording)), of: id)
        await host.goOn(with: recording)
        let session = try #require(host.session)
        companion.began(session)
        return session
    }

    /// Up the trail with 1.4 m/s: the fix of a second, so many metres beside it.
    private func fix(_ second: Int, aside: Double = 0) -> RawFormat.GPSLine {
        RawFormat.GPSLine(
            ts: begunAt + 1 + Double(second), lat: 45 + Double(second) * 1.4 / 111_195, lon: -83.5 + aside / 78_600,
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
        session.watch(true)
        await pass(1)
        walkThere(0...30)
        await pass(4)
        #expect(abs(session.tracker.distance - 42) < 5)
        session.watch(false)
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

    // MARK: Two hikes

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
    /// The system says so on a queue of its own. That once ended the app whenever the other device was away.
    @Test func aLostWordDoesNoHarm() async throws {
        #if os(watchOS)
            let wire = PhoneWire()
        #else
            let wire = WatchWire()
        #endif
        #expect(!wire.isReachable)
        wire.send(Data([1]))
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
