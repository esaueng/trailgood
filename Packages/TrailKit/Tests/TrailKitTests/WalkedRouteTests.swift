import Foundation
import Testing
import WaterKit

@testable import TrailKit

// MadeGood has some of its own.
private typealias Route = TrailKit.Route
private typealias RouteStore = TrailKit.RouteStore

/// A route made from a finished hike, to walk it again.
struct WalkedRouteTests {
    private typealias Place = (east: Double, north: Double)

    /// The same numbers every time.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    /// How far GPS is out, m. It drifts, so places one after the other are out by nearly the same.
    private struct Drift {
        var generator: Dice
        var (east, north) = (0.0, 0.0)
        let size: Double

        init(_ seed: UInt64, size: Double) { (generator, self.size) = (Dice(state: seed), size) }

        private mutating func normal() -> Double {
            let (u, v) = (Double.random(in: 1e-9...1, using: &generator), Double.random(in: 0...1, using: &generator))
            return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
        }

        mutating func next() -> Place {
            // Half a minute until it is out in another way.
            let stays = exp(-1.0 / 30)
            let change = size * (1 - stays * stays).squareRoot()
            east = stays * east + change * normal()
            north = stays * north + change * normal()
            return (east, north)
        }
    }

    /// From place to place at 1.3 m/s, a fix a second.
    private static func fixes(
        _ places: [Coordinate], seed: UInt64 = 1, drift size: Double = 5, from start: Double = 0
    ) -> [GPSFix] {
        let path = TrailGraph.Edge(places)
        var drift = Drift(seed, size: size)
        return stride(from: 0, through: path.length, by: 1.3).enumerated().map { second, offset in
            let (place, out) = (path.point(at: offset), drift.next())
            let north = 180 / (.pi * Geo.earthRadius)
            let east = north / cos(place.latitude * .pi / 180)
            return GPSFix(
                t: start + Double(second), latitude: place.latitude + out.north * north,
                longitude: place.longitude + out.east * east, horizontalAccuracy: max(size, 3), speed: 1.3,
                speedAccuracy: 0.3)
        }
    }

    /// - Parameter pause: From when to when the hiker takes a break, s.
    private static func walks(_ fixes: [GPSFix], pause: ClosedRange<Double>? = nil) -> [[WalkedPiece]] {
        var tracker = HikeTracker(withoutTrailFrom: fixes.first?.t ?? 0)
        for (index, fix) in fixes.enumerated() {
            if let pause, fix.t > pause.upperBound, index > 0, fixes[index - 1].t < pause.lowerBound {
                tracker.pause(at: pause.lowerBound)
                tracker.goOn(at: pause.upperBound)
            }
            tracker.ingest(fix)
        }
        return tracker.walks
    }

    private static func route(_ line: [Coordinate]) -> Route {
        Route(name: "Mine", savedAt: 0, line: line, walkedOn: UUID())
    }

    private static func walked(
        _ places: [Coordinate], on network: TrailNetwork = TrailNetwork(hikes: []), seed: UInt64 = 1, drift: Double = 5
    ) throws -> RoutePlan {
        let line = try #require(network.line(walked: walks(fixes(places, seed: seed, drift: drift))))
        #expect(line.left == 0)
        return network.plan(route(line.line))
    }

    /// Walks a route from its beginning with GPS that is out in another way than the first time. Returns all that was told.
    private static func follow(
        _ plan: RoutePlan, over places: [Coordinate]? = nil, seed: UInt64, drift: Double = 5
    ) -> (tracker: HikeTracker, events: [HikeTracker.Event], left: [Double]) {
        var tracker = HikeTracker(graph: TrailGraph(hike: plan.hike), startedAt: 0, course: plan.hike.course)
        var events: [HikeTracker.Event] = []
        var left: [Double] = []
        var walk = fixes(places ?? plan.route.line, seed: seed, drift: drift)
        // And stands there for a while.
        if let last = walk.last {
            for second in 1...30 {
                var fix = last
                (fix.t, fix.speed) = (last.t + Double(second), 0)
                walk.append(fix)
            }
        }
        for fix in walk {
            events += tracker.ingest(fix)
            if case .on(let place)? = tracker.onRoute { left.append(place.left) }
        }
        return (tracker, events, left)
    }

    private static let bent = [at(0, 0), at(300, 40), at(500, 300), at(480, 700), at(900, 900)]
    private static let around = [at(0, 0), at(400, 0), at(600, 300), at(400, 600), at(0, 500), at(0, 0)]

    // MARK: Where there is no trail

    @Test(arguments: 1..<9 as Range<UInt64>) func aWayThereAndBackIsOnePath(seed: UInt64) throws {
        let plan = try Self.walked(Self.bent + Self.bent.dropLast().reversed(), seed: seed)
        #expect(plan.isReady && plan.known.isEmpty && plan.along.isEmpty)
        #expect(plan.route.shape == .thereAndBack)
        let length = 2 * Route.length(of: Self.bent)
        #expect(abs(plan.route.length - length) < 0.05 * length)
        #expect(abs(plan.ownLength - plan.route.length) < 1)
        // The path is there once.
        #expect(plan.hike.lines.count == 1 && plan.hike.ownStretches == plan.hike.lines)
        #expect(abs(Route.length(of: plan.hike.lines[0]) - plan.route.length / 2) < 30)

        let (tracker, events, left) = Self.follow(
            plan, over: Self.bent + Self.bent.dropLast().reversed(), seed: seed + 50)
        #expect(events == [.reachedTrail, .backAtStart])
        #expect(tracker.isAtEnd && left.first ?? 0 > 0.9 * length && left.last ?? 1 < 30)
        #expect(zip(left, left.dropFirst()).allSatisfy { $1 < $0 + 60 })
    }

    @Test(arguments: 1..<9 as Range<UInt64>) func aLoopEndsWhereItBegins(seed: UInt64) throws {
        let plan = try Self.walked(Self.around, seed: seed)
        #expect(plan.isReady && plan.route.shape == .loop && plan.route.line.first == plan.route.line.last)
        // It can be walked the other way round too.
        for places in [Self.around, Self.around.reversed()] {
            let (tracker, events, _) = Self.follow(plan, over: places, seed: seed + 50)
            #expect(events == [.reachedTrail, .backAtStart] && tracker.isAtEnd)
        }
    }

    /// To a loop and back the same way: the way there is one path, and the loop hangs on it.
    @Test(arguments: 1..<9 as Range<UInt64>) func theWayToALoopIsOnePath(seed: UInt64) throws {
        let stem = [at(-600, -200), at(-300, 0), at(0, 0)]
        let places = stem + Self.around.dropFirst() + stem.dropLast().reversed()
        let plan = try Self.walked(places, seed: seed)
        #expect(plan.isReady && plan.route.shape == .loop)
        let line = plan.route.line
        #expect(zip(line, line.reversed()).prefix { $0 == $1 }.count >= 3)
        let graph = TrailGraph(hike: plan.hike)
        let length = Route.length(of: places)
        #expect(abs(graph.length - (length - Route.length(of: stem))) < 0.08 * length)

        // From the far side of the loop the way back is round it and over the stem.
        let half = Array(places.prefix(6))
        let (tracker, _, _) = Self.follow(plan, over: half, seed: seed + 50)
        let way = try #require(tracker.wayBack)
        #expect(way.length < 1.1 * min(Route.length(of: half), length - Route.length(of: half)))
        let (_, events, _) = Self.follow(plan, over: places, seed: seed + 50)
        #expect(events == [.reachedTrail, .backAtStart])
    }

    @Test func aWayFromHereToThereStaysOne() throws {
        let plan = try Self.walked(Self.bent)
        #expect(plan.isReady && plan.route.shape == .oneWay)
        let (_, events, _) = Self.follow(plan, over: Self.bent, seed: 9)
        #expect(events == [.reachedTrail, .endOfRoute])
    }

    @Test func whoLeavesTheirOwnWayIsTold() throws {
        let plan = try Self.walked(Self.bent)
        let (tracker, events, _) = Self.follow(plan, over: [at(0, 0), at(300, 40), at(700, 40)], seed: 9)
        #expect(events == [.reachedTrail, .offTrail] && tracker.status == .offTrail)
        #expect(tracker.wayBack != nil)
    }

    // MARK: On trails and off them

    /// West to east for 2 km, with one to the north in the middle.
    private static let main = [at(-1000, 0), at(0, 0), at(1000, 0)]
    private static let side = [at(0, 0), at(0, 800)]

    @Test(arguments: 1..<9 as Range<UInt64>) func followsTheTrailWhereItIsOnOne(seed: UInt64) throws {
        let network = TrailNetwork(hikes: [hike("main", [Self.main, Self.side])])
        // Along the trail, over a field, and on the side trail back to it.
        let places = [at(-800, 0), at(-300, 0), at(-300, 500), at(0, 500), at(0, 0), at(-800, 0)]
        let plan = try Self.walked(places, on: network, seed: seed)
        #expect(plan.isReady && plan.along.map(\.id) == ["main"])
        // The bit over the field, and nothing else. GPS can't tell to the step where it leaves the trail.
        #expect(plan.own.count == 1 && plan.known.count == 2)
        #expect(abs(plan.ownLength - 800) < 80)
        #expect(
            plan.known.joined().allSatisfy { place in
                [Self.main, Self.side].contains { place.distance(to: $0) < 1 }
            })
        // Nobody knows how high it goes there, nor whether it is closed.
        #expect(plan.climb == nil && plan.hike.access.status == .unknown)
        // It has dots, as nobody knows whose land it is, and the trails don't.
        let land = plan.hike.byLand([plan.route.line])
        #expect(land.mayBePrivate.count == 1 && plan.hike.mayBePrivate == nil && plan.mayBePrivate.isEmpty)
        #expect(abs(land.mayBePrivate.reduce(0) { $0 + Route.length(of: $1) } - plan.ownLength) < 5)

        let (tracker, events, _) = Self.follow(plan, over: places, seed: seed + 50)
        #expect(events == [.reachedTrail, .backAtStart] && tracker.isAtEnd)
    }

    @Test(arguments: 1..<9 as Range<UInt64>) func aHikeOnTrailsIsARouteLikeAnyOther(seed: UInt64) throws {
        let network = TrailNetwork(hikes: [hike("main", [Self.main, Self.side])])
        let there = [at(-20, 700), at(0, 600), at(0, 0), at(700, 0)]
        let plan = try Self.walked(there + there.dropLast().reversed(), on: network, seed: seed, drift: 8)
        #expect(plan.isReady && plan.own.isEmpty && plan.known.count == 1)
        #expect(plan.route.shape == .thereAndBack)
        #expect(plan.hike.ownStretches.isEmpty && plan.hike.access.status == .unknown)
        // It can be changed.
        let builder = RouteBuilder(network: network, changing: plan)
        #expect(abs(Route.length(of: builder.line) - plan.route.length) < 30)
    }

    /// The way from the car, when it is worth a word.
    @Test func beginsAtTheCarWhenThatIsAWay() throws {
        let network = TrailNetwork(hikes: [hike("main", [Self.main])])
        let near = try Self.walked([at(0, -35), at(0, 0), at(800, 0)], on: network, drift: 2)
        #expect(near.isReady && near.own.isEmpty && near.ends.count == 1)
        let far = try Self.walked([at(0, -120), at(0, 0), at(800, 0)], on: network, drift: 2)
        #expect(far.isReady && far.own.count == 1 && abs(far.ownLength - 120) < 15)
    }

    // MARK: What is closed

    @Test func leadsNobodyOverWhatWasClosedSince() throws {
        let places = [at(-800, 0), at(-300, 0), at(-300, 500), at(0, 500), at(0, 0), at(-800, 0)]
        let open = TrailNetwork(hikes: [hike("main", [Self.main, Self.side])])
        let line = try Self.walked(places, on: open).route.line
        let closed = TrailNetwork(hikes: [
            hike("main", [Self.main, Self.side], closed: [[at(0, 100), at(0, 300)]], reasons: ["Bridge out"])
        ])
        let plan = closed.plan(Self.route(line))
        #expect(!plan.isReady && plan.hike.route == nil && plan.reasons == ["Bridge out"])
        #expect(abs(plan.closedLength - 200) < 10)
        // It says where the rest is.
        #expect(plan.own.count == 1 && !plan.known.isEmpty)
        // Of a part that is closed somewhere unknown, nobody can say that it isn't here.
        let unplaced = TrailNetwork(hikes: [
            hike("main", [Self.main, Self.side], status: .partlyClosed, isPlaced: false)
        ])
        #expect(!unplaced.plan(Self.route(line)).isReady)
        #expect(unplaced.plan(Self.route(line)).unplaced == ["Main"])
    }

    @Test(arguments: [0.0, 4, 8]) func leadsNobodyAcrossAClosedTrail(from end: Double) throws {
        // The hiker's own way over a closed trail, or up to it.
        let shut = [at(300, -400), at(300, 400)]
        let network = TrailNetwork(hikes: [hike("main", [shut], closed: [shut], status: .closed, reasons: ["Flood"])])
        for places in [[at(0, 0), at(600, 0)], [at(0, 0), at(300 - end, 0)]] {
            let plan = network.plan(Self.route(places))
            #expect(!plan.isReady && plan.closed.count == 1 && plan.reasons == ["Flood"])
        }
        #expect(network.plan(Self.route([at(0, 0), at(270, 0)])).isReady)
    }

    /// From the end of an open trail right over a closed one that ends there too.
    @Test func leadsNobodyOverAClosedPartAtTheEndOfATrail() throws {
        let open = [at(-500, 0), at(0, 0)]
        let shut = [at(8, -300), at(8, 300)]
        let network = TrailNetwork(hikes: [hike("main", [open, shut], closed: [shut])])
        #expect(!network.plan(Self.route([at(-400, 0), at(0, 0), at(300, 0)])).isReady)
        // Away from a junction with a closed trail is no way over it.
        let junction = TrailNetwork(hikes: [
            hike("main", [[at(-500, 0), at(0, 0)], [at(0, 0), at(500, 0)]], closed: [[at(0, 0), at(500, 0)]])
        ])
        #expect(junction.plan(Self.route([at(-400, 0), at(0, 0), at(0, 300)])).isReady)
        #expect(!junction.plan(Self.route([at(-400, 0), at(0, 0), at(300, 20)])).isReady)
    }

    /// The hiker leaves an open trail, and walks over a closed one before the line bends away.
    @Test func aBendDoesNotHideAClosedTrail() {
        let network = TrailNetwork(hikes: [
            hike("open", [[at(-500, 0), at(0, 0)]]),
            hike("shut", [[at(-100, 11), at(0, 11)]], closed: [[at(-100, 11), at(0, 11)]]),
        ])
        let line = [at(-400, 0), at(0, 0), at(0, 14), at(400, 14)]
        #expect(!network.plan(Self.route(line)).isReady)
        #expect(!network.plan(Self.route(line.reversed())).isReady)
        // The same way with nothing closed.
        let open = TrailNetwork(hikes: [hike("open", [[at(-500, 0), at(0, 0)]])])
        #expect(open.plan(Self.route(line)).isReady && open.plan(Self.route(line.reversed())).isReady)
    }

    /// A closed bridge, and the hiker has gone around it far away.
    @Test func theWayAroundAClosedBridgeIsTheirOwn() {
        let network = TrailNetwork(hikes: [
            hike(
                "main", [[at(-500, 0), at(0, 0)], [at(0, 0), at(40, 0)], [at(40, 0), at(500, 0)]],
                closed: [[at(0, 0), at(40, 0)]])
        ])
        let around = network.plan(Self.route([at(-400, 0), at(0, 0), at(0, 150), at(40, 150), at(40, 0), at(400, 0)]))
        #expect(around.isReady && around.closed.isEmpty && around.known.count == 2 && around.own.count == 1)
        #expect(abs(around.ownLength - 340) < 40)
        // Over it is not.
        for line in [[at(-400, 0), at(400, 0)], [at(-400, 0), at(0, 4), at(40, 4), at(400, 0)]] {
            #expect(!network.plan(Self.route(line)).isReady)
        }
    }

    /// Two trails side by side are not one path, however close they are.
    @Test func backOnAnotherTrailIsNoWayBackOnTheSame() throws {
        let (out, back) = ([at(0, 0), at(400, 0)], [at(0, 15), at(400, 15)])
        let places = [at(0, 0), at(400, 0), at(400, 15), at(0, 15), at(0, 0)]
        let ends = [[at(0, 0), at(0, 15)], [at(400, 0), at(400, 15)]]
        let two = TrailNetwork(hikes: [hike("main", [out, back] + ends)])
        let plan = try Self.walked(places, on: two, drift: 1)
        #expect(plan.isReady && plan.route.shape == .loop && plan.own.isEmpty)
        #expect(plan.route.line.contains { $0.distance(to: at(200, 15)) < 1 || $0.distance(to: at(0, 15)) < 1 })
        #expect(plan.hike.lines.joined().contains { $0.distance(to: at(400, 15)) < 1 })
        // Also when both sides are drawn as one line.
        let narrow = TrailNetwork(hikes: [hike("main", [places])])
        #expect(try Self.walked(places, on: narrow, drift: 1).route.shape == .loop)
        // With one trail it is there and back.
        let one = TrailNetwork(hikes: [hike("main", [out])])
        #expect(try Self.walked(places, on: one, drift: 1).route.shape == .thereAndBack)
    }

    /// Where the trails can't be read nobody knows what is closed, so it isn't all the hiker's own way.
    @Test func withoutTheTrailsNobodyIsLed() {
        let route = Self.route(Self.bent)
        #expect(TrailNetwork(hikes: []).plan(route).isReady)
        let unread = RoutePlan(unread: route)
        #expect(!unread.isReady && unread.isUnread && unread.own.isEmpty && unread.hike.route == nil)
        #expect(unread.route == route)
    }

    // MARK: What is missing

    @Test func aShortGapIsBridgedAndALongOneIsNot() throws {
        let fixes = Self.fixes([at(0, 0), at(2000, 0)], drift: 2)
        func without(_ gap: Range<Double>) -> [[WalkedPiece]] {
            Self.walks(fixes.filter { !gap.contains($0.t * 1.3) })
        }
        let network = TrailNetwork(hikes: [])
        let short = try #require(network.line(walked: without(600..<680)))
        #expect(short.left == 0 && abs(Route.length(of: short.line) - 2000) < 40)
        let long = try #require(network.line(walked: without(600..<900)))
        #expect(abs(Route.length(of: long.line) - 1100) < 40 && abs(long.left - 600) < 40)
        // On a trail there is no doubt where the hiker went.
        let trail = TrailNetwork(hikes: [hike("main", [[at(-100, 0), at(750, 15), at(2100, 0)]])])
        let along = try #require(trail.line(walked: without(600..<900)))
        #expect(along.left == 0 && abs(Route.length(of: along.line) - 2000) < 60)
        // But not over a closed part of it.
        let shut = TrailNetwork(hikes: [
            hike("main", [[at(-100, 0), at(2100, 0)]], closed: [[at(700, 0), at(800, 0)]])
        ])
        #expect(try #require(shut.line(walked: without(600..<900))).left > 0)
    }

    /// The hiker rests on one side of a river, and goes on from the other.
    @Test func aBreakIsNotBridged() throws {
        let first = Self.fixes([at(0, 0), at(900, 0)], drift: 2)
        let end = first.last?.t ?? 0
        func resting(until place: Coordinate) -> [[WalkedPiece]] {
            let second = Self.fixes([place, at(900, 1000)], drift: 2, from: end + 600)
            return Self.walks(first + second, pause: end + 1...end + 599)
        }
        let network = TrailNetwork(hikes: [])
        let across = try #require(network.line(walked: resting(until: at(900, 80))))
        #expect(across.left > 800 && across.line.allSatisfy { $0.distance(to: [at(900, 80), at(900, 1000)]) < 15 })
        // A few steps are the same place.
        let here = try #require(network.line(walked: resting(until: at(900, 12))))
        #expect(here.left == 0 && Route.length(of: here.line) > 1800)
        // And a trail leads over the bridge.
        let trail = TrailNetwork(hikes: [hike("main", [[at(-100, 0), at(900, 0), at(900, 1100)]])])
        #expect(try #require(trail.line(walked: resting(until: at(900, 80)))).left == 0)
    }

    /// Without a break in between it is only GPS that was missing.
    @Test func aBreakIsKnownToTheTrackerOnly() {
        let first = Self.fixes([at(0, 0), at(300, 0)], drift: 2)
        let end = first.last?.t ?? 0
        let second = Self.fixes([at(300, 60), at(300, 500)], drift: 2, from: end + 60)
        #expect(Self.walks(first + second).joined().map(\.isAfterBreak) == [false, false])
        #expect(Self.walks(first + second, pause: end + 1...end + 59).joined().map(\.isAfterBreak) == [false, true])
    }

    @Test func leadsNobodyAlongADrive() throws {
        let first = Self.fixes([at(0, 0), at(700, 0)], drift: 2)
        var time = first.last?.t ?? 0
        var drive: [GPSFix] = []
        for step in 1...100 {
            time += 1
            drive.append(fix(time, 700 + Double(step) * 15, 0, speed: 15))
        }
        let second = Self.fixes([at(2200, 0), at(2200, 1500)], drift: 2, from: time + 1)
        let walks = Self.walks(first + drive + second)
        #expect(walks.count == 2)
        // Even with a trail from one to the other.
        let network = TrailNetwork(hikes: [hike("main", [[at(-100, 0), at(2200, 0), at(2200, 1600)]])])
        let line = try #require(network.line(walked: walks))
        #expect(line.left > 600 && line.line.allSatisfy { $0.distance(to: at(2200, 0)) < 1600 })
        #expect(line.line.allSatisfy { $0.distance(to: [at(2200, 0), at(2200, 1500)]) < 15 })
    }

    @Test func hardlyAnyWalkIsNoRoute() {
        let network = TrailNetwork(hikes: [])
        #expect(network.line(walked: []) == nil)
        #expect(network.line(walked: [[WalkedPiece([at(0, 0), at(60, 0)])]]) == nil)
    }

    // MARK: Whose it is

    /// The same line from somebody else is no way that the hiker knows.
    @Test func aLineFromAFileIsNotTheirOwn() throws {
        let plan = try Self.walked(Self.bent)
        let opened = try RouteFile.read(Data(RouteFile.string(plan.route).utf8))
        let theirs = TrailNetwork(hikes: []).plan(Route(name: opened.name, savedAt: 0, line: opened.line))
        #expect(!theirs.isReady && theirs.own.isEmpty && theirs.hike.route == nil)
    }

    @Test func aSharedRouteSaysNothingOfTheHike() throws {
        let hike = UUID()
        let route = Route(name: "Mine", savedAt: 1_700_000_000, line: Self.bent, walkedOn: hike)
        let file = RouteFile.string(route)
        #expect(!file.contains(hike.uuidString) && !file.contains(route.id.uuidString) && !file.contains("17000"))
        #expect(!file.contains("<time>") && !file.contains("<ele>"))
    }

    @Test func isSavedWithTheHikeItIsFrom() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RouteStore(root: root)
        let route = Self.route(Self.bent)
        try store.save(route)
        #expect(store.all() == [route] && store.all().first?.walkedOn == route.walkedOn)
        // One from before there were any is still read, as one that was drawn.
        let old =
            #"{"version":1,"id":"6F9619FF-8B86-4011-B42D-00C04FC964FF","name":"Old","savedAt":5,"line":[{"latitude":45,"longitude":-83},{"latitude":45.01,"longitude":-83}]}"#
        let drawn = try JSONDecoder().decode(Route.self, from: Data(old.utf8))
        #expect(drawn.walkedOn == nil && drawn.line.count == 2)
    }

    /// The hike on such a route goes on after the app was closed, and gives the same again.
    @Test func aHikeOnItIsSavedWithTheRoute() throws {
        let plan = try Self.walked(Self.bent)
        let recording = HikeRecording(hike: plan.hike, startedAt: 0)
        #expect(!recording.hasNoTrail && recording.route == plan.route)
        let again = try JSONDecoder().decode(HikeRecording.self, from: JSONEncoder().encode(recording))
        let route = try #require(again.route)
        let now = TrailNetwork(hikes: []).plan(route)
        #expect(now.isReady && abs(now.route.length - plan.route.length) < 5)
    }
}
