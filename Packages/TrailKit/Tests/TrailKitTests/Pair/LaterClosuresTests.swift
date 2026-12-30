import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// A hike that began with older trails than there are on the other device, or on this one by now.
struct LaterClosuresTests {
    private static let trail = [at(0, 0), at(1500, 0), at(3000, 0)]
    private static let part = [at(1000, 0), at(1200, 0)]

    private func edition(_ number: Int, _ change: (inout MadeUpEdition) -> Void) async throws -> Edition {
        let folder = try temporaryFolder()
        try MadeUpEdition.make {
            $0.number = number
            $0.hikes = ["east": ["a", "b"], "west": ["c"]]
            $0.lines = ["a": Self.trail, "b": [at(0, 5000), at(3000, 5000)]]
            change(&$0)
        }.write(to: folder)
        let store = LibraryStore(
            root: try temporaryFolder().appending(path: "Trails"), bundle: folder, keys: [MadeUpEdition.key],
            isOnWatch: true)
        return try await Library(store: store, quick: Nowhere(), slow: Nowhere()).open(isHiking: false)
    }

    private struct Nowhere: AssetSource {
        func index() async throws -> Data { throw URLError(.notConnectedToInternet) }
        func get(_ piece: AssetPiece, received: @escaping @Sendable (Int) -> Void) async throws {
            throw URLError(.notConnectedToInternet)
        }
        func stopUnwaited() async {}
        func stop(except files: [String: Bool]) async {}
    }

    /// As edition 4 has it, with nothing closed.
    private func begun(_ change: (inout MadeUpEdition) -> Void = { _ in }) async throws -> Hike {
        try #require(try await edition(4, change).hike("a"))
    }

    private func length(_ lines: [[Coordinate]]) -> Double { lines.reduce(0) { $0 + Route.length(of: $1) } }

    // MARK: What newer trails say

    @Test func aPartOfItsOwnTrail() async throws {
        let hike = try await begun()
        #expect(hike.access.status == .noClosureListed)
        let newer = try await edition(5) { $0.closedParts = ["a": [Self.part]] }
        let later = try #require(await newer.laterClosures(on: hike, from: 4))
        #expect(later.edition == 5 && !later.isUnplaced && !later.isAll)
        #expect(abs(length(later.parts.lines) - 200) < 6)
        let now = hike.with(later)
        #expect(now.access.status == .partlyClosed && !now.hasUnplacedClosure && now.course == nil)
        #expect(TrailGraph(hike: now).hasClosed && now.lines == hike.lines)
    }

    /// What is closed in older trails can be open again, and of the same there is nothing new.
    @Test func onlyNewerTrailsCount() async throws {
        let hike = try await begun()
        let other = try await edition(5) { $0.closedParts = ["a": [Self.part]] }
        for number in [5, 6, nil] { #expect(await other.laterClosures(on: hike, from: number) == nil) }
        // The hike has that one already.
        let same = try #require(try await other.hike("a"))
        let newest = try await edition(7) { $0.closedParts = ["a": [Self.part]] }
        #expect(await newest.laterClosures(on: same, from: 5) == nil)
        // Nothing closed is nothing to say, and never that it is open.
        let open = try await edition(7) { _ in }
        #expect(await open.laterClosures(on: same, from: 5) == nil)
        #expect(await newest.laterClosures(on: .withoutTrail(named: ""), from: 5) == nil)
    }

    @Test func aClosureNobodyCanPlaceIsNotGuessed() async throws {
        let hike = try await begun()
        let newer = try await edition(5) { $0.closedParts = ["a": []] }
        let later = try #require(await newer.laterClosures(on: hike, from: 4))
        #expect(later.isUnplaced && later.parts.lines.isEmpty)
        let now = hike.with(later)
        #expect(now.hasUnplacedClosure && now.isShut && now.lines(.closed).isEmpty)
    }

    /// The trail was measured anew, and its closed part is some metres beside the path the hike has.
    @Test func aClosureBesideThePathIsNotLaidOnIt() async throws {
        let hike = try await begun()
        func newer(_ aside: Double) async throws -> LaterClosures? {
            try await edition(5) {
                $0.lines["a"] = [at(0, aside), at(3000, aside)]
                $0.closedParts = ["a": [[at(1000, aside), at(1200, aside)]]]
            }.laterClosures(on: hike, from: 4)
        }
        #expect(try await newer(2)?.isUnplaced == false)
        let beside = try #require(try await newer(10))
        #expect(beside.isUnplaced && beside.parts.lines.isEmpty)
        // So far away the hiker doesn't come by there.
        #expect(try await newer(200) == nil)
    }

    @Test func allOfTheTrail() async throws {
        let hike = try await begun()
        let later = try #require(await edition(5) { $0.closed = ["a"] }.laterClosures(on: hike, from: 4))
        #expect(later.isAll)
        let graph = TrailGraph(hike: hike.with(later))
        #expect(graph.isAllClosed && hike.with(later).access.status == .closed)
    }

    /// Another trail on the same path is closed, as a whole or in part, and the record of this one doesn't say so.
    @Test(arguments: [true, false]) func anotherTrailOnThePath(isWhole: Bool) async throws {
        let hike = try await begun()
        let newer = try await edition(5) {
            $0.lines["b"] = [at(1500, 0), at(3000, 0)]
            if isWhole { $0.closed = ["b"] } else { $0.closedParts = ["b": [[at(1500, 0), at(2000, 0)]]] }
        }
        let later = try #require(await newer.laterClosures(on: hike, from: 4))
        #expect(!later.isUnplaced && abs(length(later.parts.lines) - (isWhole ? 1500 : 500)) < 6)
        // One that only crosses it isn't on the way.
        let crossing = try await edition(5) {
            $0.lines["b"] = [at(700, -500), at(700, 500)]
            $0.closed = ["b"]
        }
        #expect(await crossing.laterClosures(on: hike, from: 4) == nil)
    }

    @Test func aRouteIsNotFollowedOverAClosedPart() async throws {
        let older = try await edition(4) { _ in }
        let plan = await older.plan(Route(name: "Mine", savedAt: 0, line: [at(0, 0), at(1500, 0), at(2000, 0)]))
        #expect(plan.isReady)
        let newer = try await edition(5) { $0.closedParts = ["a": [Self.part]] }
        let later = try #require(await newer.laterClosures(on: plan.hike, from: 4))
        #expect(later.blocksRoute && !later.isUnplaced)
        #expect(plan.hike.with(later).route == nil && TrailGraph(hike: plan.hike.with(later)).hasClosed)
        // Farther on, where the route doesn't go, it stays a route, and the hiker is still warned near there.
        let beyond = try await edition(5) { $0.closedParts = ["a": [[at(2400, 0), at(2600, 0)]]] }
        let there = try #require(await beyond.laterClosures(on: plan.hike, from: 4))
        #expect(!there.blocksRoute && plan.hike.with(there).route != nil)
        let unplaced = try await edition(5) { $0.closedParts = ["a": []] }
        #expect(await unplaced.laterClosures(on: plan.hike, from: 4)?.isUnplaced == true)
    }

    /// Nothing that was closed when the hike began is left out, and a closure nobody can place stays one.
    @Test func whatWasClosedBeforeStays() throws {
        var hike = testHike([Self.trail])
        hike.access = .init(status: .partlyClosed, closedMiles: 0.1, notes: [], season: [], isPlaced: true)
        hike.sections = [.init(kind: .closed, lines: [[at(2000, 0), at(2100, 0)]])]
        let now = hike.with(LaterClosures(edition: 5, parts: [Self.part]))
        #expect(now.lines(.closed).count == 2 && !now.hasUnplacedClosure)
        hike.access.isPlaced = false
        #expect(hike.with(LaterClosures(edition: 5, parts: [Self.part])).hasUnplacedClosure)
        hike.access.status = .closed
        #expect(hike.with(LaterClosures(edition: 5, isUnplaced: true)) == hike)
        #expect(hike.with(nil) == hike)
    }

    // MARK: The hiker

    private func tracker(_ later: LaterClosures? = nil) -> HikeTracker {
        let hike = walked.with(later)
        return HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0, course: hike.course)
    }
    private var walked: Hike {
        var hike = testHike([Self.trail])
        (hike.walkMiles, hike.access.status) = (3000 / 1609.344, .noClosureListed)
        return hike
    }
    private let later = LaterClosures(edition: 5, parts: [Self.part])
    private var graph: TrailGraph { TrailGraph(hike: walked.with(later)) }

    /// Up the trail with 1.4 m/s, and never quite on it.
    private func fixes(_ seconds: Range<Int>) -> [GPSFix] {
        seconds.map { fix(Double($0), Double($0) * 1.4, sin(Double($0) / 7) * 6) }
    }

    @Test func itIsToldOnceAndBeforeTheHikerIsThere() {
        var tracker = tracker()
        #expect(tracker.ahead != nil)
        for fix in fixes(1..<400) { tracker.ingest(fix) }
        #expect(tracker.learn(graph).isEmpty)
        #expect(tracker.hasClosedPart && tracker.ahead == nil && tracker.onRoute == nil)
        var told: [HikeTracker.Event] = []
        for fix in fixes(400..<680) {
            told += tracker.ingest(fix)
            if told == [.nearClosed] {
                #expect((tracker.closedAhead ?? 0) > 40)
                break
            }
        }
        for fix in fixes(680..<710) { told += tracker.ingest(fix) }
        #expect(told == [.nearClosed])
    }

    /// Without this the hiker walks into it, and nobody says a word.
    @Test func withoutItNobodyWarns() {
        var tracker = tracker()
        let events = fixes(1..<800).flatMap { tracker.ingest($0) }
        #expect(!events.contains(.nearClosed) && !events.contains(.onClosed))
    }

    /// Whoever stands still sends no other place.
    @Test func whoStandsThereIsToldAtOnce() {
        var tracker = tracker()
        for fix in fixes(1..<780) { tracker.ingest(fix) }
        #expect(tracker.learn(graph) == [.nearClosed] && tracker.status == .onClosed)
        #expect(tracker.wayBack == nil)
        #expect(tracker.tick(at: 782).isEmpty)
        #expect(tracker.tick(at: 786) == [.onClosed])
        #expect(tracker.tick(at: 787).isEmpty)
        #expect(fixes(788..<800).flatMap { tracker.ingest($0) }.isEmpty)
    }

    /// In a break, or while GPS looks for the hiker, they can be somewhere else. It is told once that is known.
    @Test func itWaitsUntilTheHikerIsFound() {
        var tracker = tracker()
        for fix in fixes(1..<690) { tracker.ingest(fix) }
        tracker.pause(at: 690)
        #expect(tracker.learn(graph).isEmpty)
        tracker.goOn(at: 900)
        let events = fixes(690..<695).flatMap { fix in
            tracker.ingest(moved(fix, by: 211))
        }
        #expect(events.filter { $0 == .nearClosed }.count == 1)
    }
    private func moved(_ fix: GPSFix, by later: Double) -> GPSFix {
        GPSFix(
            t: fix.t + later, latitude: fix.latitude, longitude: fix.longitude,
            horizontalAccuracy: fix.horizontalAccuracy, speed: fix.speed)
    }

    /// The two devices learn it at different times, one of them perhaps never, and after a crash all is replayed with it.
    @Test func noNumberDependsOnIt() {
        var (never, early, late, replayed) = (tracker(), tracker(), tracker(), tracker(later))
        for (i, fix) in fixes(1..<1500).enumerated() {
            if i == 100 { early.learn(graph) }
            if i == 900 { late.learn(graph) }
            never.ingest(fix)
            early.ingest(fix)
            late.ingest(fix)
            replayed.ingest(fix)
        }
        #expect(never.distance > 1900)
        for tracker in [early, late, replayed] {
            #expect(tracker.distance == never.distance && tracker.movingTime == never.movingTime)
            #expect(tracker.path == never.path && tracker.end(at: 1500) == never.end(at: 1500))
        }
        // And those who know it say the same.
        for tracker in [early, late] {
            #expect(tracker.status == replayed.status && tracker.nearest == replayed.nearest)
            #expect(tracker.wayBack == replayed.wayBack && tracker.isNearClosed == replayed.isNearClosed)
        }
    }

    /// What is closed farther on, where the route doesn't go, takes nothing from it.
    @Test func aRouteThatLeadsPastItGoesOn() throws {
        var hike = testHike([Self.trail])
        hike.route = Route(name: "Mine", savedAt: 0, line: [at(0, 0), at(1500, 0), at(2000, 0)])
        let course = try #require(hike.course)
        var never = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0, course: course)
        for fix in fixes(1..<400) { never.ingest(fix) }
        var learned = never
        let beyond = hike.with(LaterClosures(edition: 5, parts: [[at(2400, 0), at(2600, 0)]]))
        learned.learn(TrailGraph(hike: beyond), keepsWalk: beyond.course != nil)
        #expect(never.onRoute != nil && learned.onRoute == never.onRoute && learned.ahead == never.ahead)
        for fix in fixes(400..<900) {
            never.ingest(fix)
            learned.ingest(fix)
        }
        #expect(never.onRoute != nil && learned.onRoute == never.onRoute && learned.hasClosedPart)
        #expect(learned.distance == never.distance)
    }

    /// Closed from end to end there is still a way out.
    @Test func allOfItClosedLeadsBack() {
        var tracker = tracker()
        for fix in fixes(1..<400) { tracker.ingest(fix) }
        let hike = walked.with(LaterClosures(edition: 5, isAll: true))
        #expect(tracker.learn(TrailGraph(hike: hike)).isEmpty && tracker.isAllClosed)
        #expect(abs((tracker.wayBack?.length ?? 0) - 558) < 5)
        let guidance = Guidance(tracker, on: hike, facing: nil, wantsWayBack: false, walksOn: false)
        #expect(guidance.now == .allClosed)
    }

    @Test func theRingGoesOnFromWhereTheHikerIs() throws {
        var tracker = tracker()
        for fix in fixes(1..<400) { tracker.ingest(fix) }
        var walk = try #require(ClosedWalk(walked.with(later)))
        #expect(walk.line.here == nil)
        walk.goOn(from: tracker, or: nil)
        #expect(abs((walk.line.here ?? 0) * walk.length - 558) < 20)
        #expect(abs((walk.closedAhead ?? 0) - 442) < 20)
    }

    // MARK: Both devices

    private func started(on side: HikeSide, newerOn newer: HikeSide) throws -> TwoDevices {
        let both = TwoDevices()
        both[newer].newer = later
        try both[side].start(walked, at: both.now)
        return both
    }

    @Test(arguments: [HikeSide.phone, .watch], [HikeSide.phone, .watch])
    func bothKnowWhatEitherDoes(recorder: HikeSide, newer: HikeSide) throws {
        let both = try started(on: recorder, newerOn: newer)
        both.run(10)
        #expect(both.phone.closures == later && both.watch.closures == later)
        both.run(600)
        #expect(both.phone.learned == 1 && both.watch.learned == 1)
        // What the hike began with stays as it was.
        #expect(try both.phone.paper?.value(HandedHike.self).hike.sections.isEmpty == true)
    }

    @Test(arguments: 1...20) func aBadLinkOnlyTakesLonger(seed: Int) throws {
        let both = TwoDevices(seed: UInt64(seed))
        both.trouble = 0.3
        both.watch.newer = later
        try both.phone.start(walked, at: both.now)
        both.run(200)
        #expect(both.phone.closures == later && both.phone.learned == 1 && both.watch.learned == 1)
    }

    /// Out of reach each has what its own trails say, and the rest comes once they meet.
    @Test func outOfReachItComesLater() throws {
        let both = TwoDevices()
        try both.phone.start(walked, at: both.now)
        both.run(10)
        both.isConnected = false
        both.watch.newer = later
        both.watch.quit()
        both.watch.open(at: both.now)
        both.run(200)
        #expect(both.watch.closures == later && both.phone.closures == nil)
        both.isConnected = true
        both.run(60)
        #expect(both.phone.closures == later && both.phone.learned == 1)
    }

    /// Opened again in the middle of the hike it has it from its own disk, or from the other one.
    @Test(arguments: [HikeSide.phone, .watch], [true, false])
    func anAppThatWasClosedKnowsIt(quits: HikeSide, isSaved: Bool) throws {
        let both = try started(on: .phone, newerOn: .watch)
        both.run(20)
        both[quits].quit()
        if !isSaved { (both[quits].closures, both[quits].newer) = (nil, nil) }
        both.run(5)
        both[quits].open(at: both.now)
        both.run(90)
        #expect(both[quits].closures == later)
        #expect(both[quits].learned == (isSaved ? 1 : 2))
    }

    /// Nothing of it is left for the next hike.
    @Test func theNextHikeBeginsWithout() throws {
        let both = try started(on: .phone, newerOn: .watch)
        both.run(20)
        both.phone.press(.end, at: both.now)
        both.run(5)
        #expect(!both.watch.isHiking)
        (both.phone.closures, both.watch.closures, both.watch.newer) = (nil, nil, nil)
        try both.phone.start(walked, at: both.now)
        both.run(60)
        #expect(both.watch.isHiking && both.phone.closures == nil && both.watch.closures == nil)
    }

    // MARK: Older apps

    private func parts(_ data: Data) throws -> [String: Any] {
        try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// The watch has newer trails, and the app on the iPhone knows nothing of this yet.
    @Test func anOlderAppIsSentNothingAndReadsTheRest() throws {
        var (phone, watch) = (HikePair(side: .phone), HikePair(side: .watch))
        var recording = HikeRecording(hike: walked, startedAt: 0, pace: .rule)
        recording.beginStretch(by: .phone, after: 0)
        let copy = HikeCopy(recording, lines: [])
        phone.begin(copy, papers: [], at: 0)
        watch.begin(copy, papers: [], at: 0)
        watch.know(later, of: recording.id)
        var knowsIt = false
        for (time, isOld) in [(1.0, true), (2, true), (3, false), (4, false)] {
            let said = phone.speak(at: time, isAsking: true)
            var parts = try parts(try #require(said).encoded())
            #expect(parts["knows"] != nil && parts["closures"] == nil)
            // What an older app says has no such part.
            if isOld { parts["knows"] = nil }
            let word = try HikeWord(
                encoded: PropertyListSerialization.data(fromPropertyList: parts, format: .binary, options: 0))
            _ = watch.hear(word, at: time)
            let spoken = watch.speak(at: time, isAsking: true)
            let answer = try #require(spoken)
            #expect((answer.closures != nil) == !(isOld || knowsIt))
            // All of its other parts are as they were.
            #expect(answer.version == 1 && answer.hike?.outline.id == recording.id)
            for case .learn(let learned, let id) in phone.hear(answer, at: time) {
                #expect(learned == later && id == recording.id && !knowsIt)
                knowsIt = true
            }
        }
        #expect(knowsIt)
    }

    /// One that would leave no room for the fixes stays where it is.
    @Test func tooManyAreNotSent() throws {
        var random = SystemRandomNumberGenerator()
        let long = (0..<20_000).map { at(Double($0), Double.random(in: 0..<100, using: &random)) }
        let both = TwoDevices()
        both.watch.newer = LaterClosures(edition: 5, parts: [long])
        try both.phone.start(walked, at: both.now)
        both.run(60)
        #expect(both.watch.isHiking && both.watch.closures != nil && both.phone.closures == nil)
    }

    // MARK: On the disk

    @Test func itIsBesideTheHikeUntilThatIsOver() throws {
        let store = HikeStore(root: try temporaryFolder())
        var recording = HikeRecording(hike: walked, startedAt: 0, pace: .rule)
        recording.beginStretch(by: .phone, after: 0)
        try store.save(recording)
        try store.save(HikePaper(.hike, HandedHike(walked, recording)), of: recording.id)
        #expect(store.closures(of: recording.id) == nil)
        try store.save(later, of: recording.id)
        #expect(store.closures(of: recording.id) == later)
        #expect(try store.paper(of: recording.id)?.value(HandedHike.self).hike.sections.isEmpty == true)
        // The hike as the other device has it takes its place.
        try store.take(HikeCopy(recording, lines: []))
        #expect(store.closures(of: recording.id) == later)
        recording.end(.init(at: 10, distance: 0), fixes: 0)
        try store.save(recording)
        #expect(store.closures(of: recording.id) == nil)
    }
}
