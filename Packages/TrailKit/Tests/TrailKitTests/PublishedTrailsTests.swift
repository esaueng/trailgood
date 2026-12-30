import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// The trails from `scripts/get-pack.sh`, as they were published. They are not in git, so these tests are skipped without
/// them.
private let folder = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../../Pack/Trails", directoryHint: .isDirectory).standardizedFileURL

/// Where the data has heights, every walk has a profile that climbs what the list and the page say, there and back as well.
/// They round to 10 ft for each way, and the app takes its heights at other places along the walk, so a rise of about 2 m can
/// count in one and not in the other. No walk has a climb where a height is missing. Returns how many walks have a profile.
func walksWithTheirClimb(in edition: Edition) async throws -> Int {
    var (known, near) = (0, 0)
    for region in edition.regions {
        let hikes = try await edition.hikes(in: region.id)
        // Editions from before 2027 have none at all.
        guard hikes.contains(where: { $0.heights != nil }) else { continue }
        for hike in hikes {
            guard let course = hike.course else {
                // The app can't draw some walks as one line. Their climb is right as long as all heights are known.
                #expect(hike.walk?.climbFeet == nil || hike.relief != nil, "\(hike.id): heights are missing")
                continue
            }
            guard let profile = hike.elevation(along: course) else {
                #expect(hike.walk?.climbFeet == nil, "\(hike.id) has a climb and no profile")
                continue
            }
            #expect(profile.lowest.height > 170 && profile.highest.height < 610, "\(hike.id)")
            guard let walk = hike.walk, let feet = walk.climbFeet else { continue }
            #expect(walk == edition.outline(hike.id)?.walk, "\(hike.id)")
            let climb = profile.climb * 3.28084
            #expect(abs(climb - feet) <= max(30, feet * 0.06), "\(hike.id): \(climb) ft, and in the data \(feet)")
            known += 1
            if abs(climb - feet) <= max(15, feet * 0.06) { near += 1 }
        }
    }
    #expect(Double(near) >= Double(known) * 0.98, "\(near) of \(known)")
    return known
}

@Suite(.enabled(if: FileManager.default.fileExists(atPath: folder.path), "run scripts/get-pack.sh first"))
struct PublishedTrailsTests {
    /// Opened once, by the key that the app has.
    private static let edition = Task {
        let library = Library.inApp(root: try temporaryFolder().appending(path: "Library"), bundle: folder).library
        return try await library.open(isHiking: false)
    }

    /// The region that the routes and walks below are tried in.
    private static func hikes() async throws -> [Hike] {
        try await edition.value.hikes(in: "northeast-michigan")
    }

    /// All hikes of the state on which something is closed.
    private static func shut() async throws -> [Hike] {
        let edition = try await edition.value
        var hikes: [Hike] = []
        for outline in edition.hikes where [.closed, .partlyClosed, .rerouted].contains(outline.access.status) {
            if let hike = try await edition.hike(outline.id) { hikes.append(hike) }
        }
        return hikes
    }

    /// On the watch the file of a region is read once for all of them, and on the iPhone it is there already.
    @Test(arguments: [true, false]) func findsWhatBeginsAtAPlace(isOnWatch: Bool) async throws {
        let root = try temporaryFolder().appending(path: "Library")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let edition =
            isOnWatch
            ? try await Library.onWatch(root: root, bundle: folder).open(isHiking: false)
            : try await Self.edition.value
        func ids(_ latitude: Double, _ longitude: Double) async throws -> Set<Hike.ID> {
            Set(
                try await edition.hikes(beginningAt: Coordinate(latitude: latitude, longitude: longitude)).map {
                    #expect(!$0.isOutline)
                    return $0.id
                })
        }
        #expect(try await ids(44.646303, -83.296375) == ["cedar-run-nature-trail"])
        #expect(try await ids(44.92567, -84.31351).count > 1)
        // In a wood, and on the same trail, but not where it begins.
        #expect(try await ids(44, -84).isEmpty)
        #expect(try await ids(44.647874, -83.296318).isEmpty)
    }

    @Test func theAppComesWithAllOfMichigan() async throws {
        let edition = try await Self.edition.value
        #expect(edition.regions.count == 13 && edition.hikes.count > 2500)
        #expect(edition.attribution.contains("OpenStreetMap"))
        let overview = try #require(edition.overview)
        #expect(try Data(contentsOf: overview, options: .mappedIfSafe).prefix(7) == Data("PMTiles".utf8))
        for hike in edition.hikes {
            #expect(hike.mark != nil && !hike.lines.isEmpty, "\(hike.id)")
            // Something can be read about a trail without telling whether it is closed: a park's note.
            let isRead = hike.access.status != .unknown || !hike.access.notes(of: .parks).isEmpty
            #expect((hike.access.asOf != nil) == isRead, "\(hike.id)")
        }
        try edition.check()
    }

    /// Whoever hiked with the version that had one region still finds each of its trails.
    @Test func theTrailsOfTheFirstVersionAreStillThere() async throws {
        let edition = try await Self.edition.value
        for id in ["cedar-run-nature-trail", "chippewa-hills-pathway", "high-country-pathway", "norway-ridge-pathway"] {
            #expect(edition.outline(id)?.region == "northeast-michigan", "\(id)")
        }
    }

    /// The app on a watch.
    private static func onWatch() async throws -> Edition {
        let app = try temporaryFolder().appending(path: "Trails")
        try FileManager.default.copyItem(at: folder, to: app)
        for file in try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)
        where file.lastPathComponent.hasPrefix("overview") { try FileManager.default.removeItem(at: file) }
        let library = Library.onWatch(root: try temporaryFolder().appending(path: "Library"), bundle: app)
        return try await library.open(isHiking: false)
    }

    /// The watch looks at a route just as the phone does, in every region, and also where something is closed.
    @Test func aRouteIsTheSameOnTheWatch() async throws {
        let (watch, phone) = (try await Self.onWatch(), try await Self.edition.value)
        func size(_ hike: Hike) -> Int { hike.lines.joined().count }
        // Small ones, as each takes a while.
        var hikes = Array(try await Self.shut().sorted { size($0) < size($1) }.prefix(8))
        for region in phone.regions {
            let small = try #require(
                phone.hikes.filter { $0.region == region.id && $0.lines.count == 1 }.min { size($0) < size($1) })
            hikes.append(try #require(await phone.hike(small.id)))
        }
        var (ready, blocked, climbs) = (0, 0, 0)
        for hike in hikes {
            let route = Route(name: "Mine", savedAt: 0, line: hike.lines[0])
            let (here, there) = (await phone.plan(route), await watch.plan(route))
            #expect(!there.isUnread && here.isReady == there.isReady && here.route == there.route, "\(hike.id)")
            #expect(here.hike == there.hike && here.closed == there.closed, "\(hike.id)")
            #expect(here.climb == there.climb && here.unplaced == there.unplaced, "\(hike.id)")
            if there.isReady { ready += 1 } else { blocked += 1 }
            if there.climb != nil { climbs += 1 }
        }
        #expect(ready > 5 && blocked > 5 && climbs > 5, "\(ready) \(blocked) \(climbs)")
    }

    /// The watch app has the same files, without the coarse map, and reads only the hikes it needs.
    @Test func theWatchHasTheSameTrails() async throws {
        let (watch, phone) = (try await Self.onWatch(), try await Self.edition.value)
        #expect(watch.number == phone.number && watch.hikes == phone.hikes && watch.overview == nil)
        for region in phone.regions {
            let hikes = try await phone.hikes(in: region.id)
            // The first, the last and one in between, as each takes a while.
            for var hike in [hikes[0], hikes[hikes.count / 2], hikes[hikes.count - 1]] {
                // The watch draws no profile. The climb of the walk is with the walk, so it has that.
                hike.heights = nil
                #expect(try await watch.hike(hike.id) == hike, "\(hike.id)")
            }
        }
    }

    /// On the watch every trail can be found by its region and its place, in lists that end.
    @Test func everyTrailIsInOnePlace() async throws {
        let edition = try await Self.edition.value
        let places = await edition.places()
        #expect(Set(places.keys) == Set(edition.regions.map(\.id)))
        #expect(places.values.joined().flatMap(\.hikes).map(\.id).sorted() == edition.hikes.map(\.id).sorted())
        for (region, places) in places {
            #expect(!places.contains { $0.name.isEmpty || $0.hikes.isEmpty } && places.count <= 100, "\(region)")
            for place in places {
                #expect(place.hikes.allSatisfy { $0.region == region && $0.place == place.name })
                // Oakland County has the most, 162.
                #expect(place.hikes.count <= 200, "\(place.name)")
            }
        }
    }

    /// The app joins the lines itself, so it must agree with what TrailGood Data worked out in Python.
    @Test func everyHikeMatchesTheDataProject() async throws {
        let hikes = try await Self.hikes()
        for hike in hikes {
            let graph = TrailGraph(lines: hike.lines)
            let miles = graph.length / 1609.344
            #expect(abs(miles - hike.trailMiles) <= max(0.02, hike.trailMiles * 0.005), "\(hike.id): \(miles)")
            let start = graph.origin(at: try #require(graph.nearest(to: hike.lines[0][0])))
            let isWhole = start.toNode.allSatisfy(\.isFinite)
            #expect(isWhole == (hike.shape != .disconnected), "\(hike.id)")
        }
    }

    /// Every closed stretch must be found on the lines, or a way could lead along it. Where the data says that it can't
    /// place one, nobody is led along any part of the trail.
    @Test func closedStretchesAreFoundOnTheTrail() async throws {
        let hikes = try await Self.shut()
        for hike in hikes {
            if hike.hasUnplacedClosure {
                #expect(!hike.givesDirections && hike.course == nil, "\(hike.id)")
                #expect(TrailNetwork(hikes: [hike]).open.isEmpty, "\(hike.id)")
                continue
            }
            let listed = TrailGraph(lines: hike.lines(.closed)).length
            let graph = TrailGraph(lines: hike.lines, closed: hike.lines(.closed))
            let found = graph.edges.filter(\.isClosed).reduce(0) { $0 + $1.length }
            #expect(abs(found - listed) <= 1 + listed * 0.001, "\(hike.id): \(found) of \(listed) m")
            #expect(abs(graph.length - TrailGraph(lines: hike.lines).length) < 1)
            // One that is closed from end to end keeps its ways.
            #expect(TrailGraph(hike: hike).hasClosed == (hike.access.status == .partlyClosed), "\(hike.id)")
        }
    }

    @Test func highCountryPathwayGoesRoundItsClosedBridge() async throws {
        let hikes = try await Self.hikes()
        let hike = try #require(hikes.first { $0.id == "high-country-pathway" })
        guard hike.access.status == .partlyClosed else { return }
        let graph = TrailGraph(hike: hike)
        #expect(graph.hasClosed)
        #expect(!hike.lines(.reroute).isEmpty)
        // The reroute joins both sides, so every open place still has a way back.
        let start = graph.origin(at: try #require(graph.nearest(to: hike.lines[0][0], closed: false)))
        for line in hike.lines {
            let place = try #require(graph.nearest(to: line[line.count / 2]))
            #expect((graph.distance(from: start, to: place) != nil) == !graph.isClosed(at: place))
        }
    }

    /// Both trails come back to their own side, as one line each.
    @Test(arguments: [("jewell-lake-nature-trail", 260.0), ("horseshoe-lake-nature-trail", 160)])
    func aLoopOnAStickLeadsBackTheShortWay(id: String, most: Double) async throws {
        let hikes = try await Self.hikes()
        let line = try #require(hikes.first { $0.id == id }).lines[0]
        let graph = TrailGraph(lines: [line])
        let start = graph.origin(at: try #require(graph.nearest(to: line[0])))
        let end = try #require(graph.nearest(to: line[line.count - 1]))
        let back = try #require(graph.distance(from: start, to: end))
        #expect(back < most, "\(back) of \(graph.length) m")
    }

    @Test func walksClimbAsMuchAsTheDataSays() async throws {
        _ = try await walksWithTheirClimb(in: Self.edition.value)
    }

    // MARK: Routes

    /// Once for all of these tests, as it takes seconds without optimization.
    private static let network = Task { try await TrailNetwork(hikes: hikes()) }

    /// The same places every time, but any of them.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    @Test func theNetworkHasEveryTrailOnce() async throws {
        let network = try await Self.network.value
        let hikes = network.hikes
        for (index, hike) in hikes.enumerated() {
            let own = network.graph.edges.filter { $0.owners.contains(index) }
            let miles = own.reduce(0) { $0 + $1.length } / 1609.344
            #expect(abs(miles - hike.trailMiles) <= max(0.03, hike.trailMiles * 0.01), "\(hike.id): \(miles)")
            #expect(
                own.contains(where: \.isClosed) == [.closed, .partlyClosed].contains(hike.access.status), "\(hike.id)")
        }
        // Three pairs of hikes share about 7 miles.
        let total = hikes.reduce(0) { $0 + $1.trailMiles }
        #expect(network.graph.length / 1609.344 < total - 6)
    }

    /// Whatever is tapped, no route lies on a closed part, and each is found again when it is opened.
    @Test(arguments: 0..<6) func noRouteLeadsOverAClosedPart(part: Int) async throws {
        let network = try await Self.network.value
        let hikes = network.hikes
        let closed = TrailGraph(lines: hikes.flatMap { $0.lines(.closed) })
        var dice = Dice(state: 42 + UInt64(part))
        var built = 0
        let open = hikes.enumerated().filter { $0 % 6 == part && $1.access.status != .closed && !$1.hasUnplacedClosure }
        for hike in open.map(\.element) {
            for _ in 0..<3 {
                // From one end of a closed part to the other, where the way over it would be the shortest, else anywhere.
                let places =
                    hike.lines(.closed).randomElement(using: &dice).map { [$0[0], $0[$0.count - 1]] }
                    ?? (0..<4).compactMap { _ in
                        hike.lines.randomElement(using: &dice)?.randomElement(using: &dice)
                    }
                var builder = RouteBuilder(network: network)
                for place in places { _ = builder.add(place, within: 60) }
                if Bool.random(using: &dice) { builder.closeLoop() } else { builder.goBack() }
                guard builder.isRoute, builder.length < 60_000 else { continue }
                built += 1
                let edge = TrailGraph.Edge(builder.line)
                func isOnClosed(_ offset: Double) -> Bool {
                    guard offset >= 0, offset <= edge.length else { return false }
                    // The closed parts are this close to their trail. With more, a trail that crosses one at a shallow angle
                    // would be on it for some metres.
                    return closed.nearest(to: edge.point(at: offset)).map { $0.distance < 0.1 } ?? false
                }
                // Passing the end of a closed trail or crossing one is not walking on it. Two places in a row are.
                for place in stride(from: 0, through: edge.length, by: 5) where isOnClosed(place) {
                    let before = (1...10).prefix { isOnClosed(place - Double($0)) }.count
                    let after = (1...10).prefix { isOnClosed(place + Double($0)) }.count
                    #expect(before + after == 0, "\(hike.id): \(before + after) m on a closed trail")
                }
                let plan = network.plan(Route(name: "", savedAt: 0, line: builder.line))
                #expect(plan.isReady, "\(hike.id): \(plan.unknownLength) \(plan.closedLength) \(plan.known.count)")
                #expect(abs(plan.route.length - builder.length) < 10 + builder.length * 0.01, "\(hike.id)")
            }
        }
        #expect(built > 9)
    }

    /// Next to the closed bridge: a route takes the way around it, and one from before it closed is refused.
    @Test func highCountryRoutesStayOffTheClosedBridge() async throws {
        let network = try await Self.network.value
        let hikes = network.hikes
        let index = try #require(hikes.firstIndex { $0.id == "high-country-pathway" })
        guard hikes[index].access.status == .partlyClosed, let bridge = hikes[index].lines(.closed).first else {
            return
        }
        let (from, to) = (bridge[0], bridge[bridge.count - 1])
        var before = hikes
        before[index].access.status = .noClosureListed
        before[index].sections = []
        var old = RouteBuilder(network: TrailNetwork(hikes: before))
        #expect(old.add(from, within: 30) == nil && old.add(to, within: 30) == nil)
        let bridgeLength = TrailGraph(lines: [bridge]).length
        #expect(abs(old.length - bridgeLength) < 60)

        let plan = network.plan(Route(name: "", savedAt: 0, line: old.line))
        #expect(!plan.isReady)
        #expect(plan.closedLength > bridgeLength * 0.8)
        // Its north end is a junction with open trails. From there to the trail south of the river.
        var new = RouteBuilder(network: network)
        #expect(new.add(to, within: 30) == nil)
        #expect(new.add(Coordinate(latitude: 45.109011, longitude: -84.383973), within: 30) == nil)
        #expect(new.length > 3 * bridgeLength)
        let onBridge = TrailGraph(lines: [bridge])
        #expect(new.line.dropFirst().allSatisfy { onBridge.nearest(to: $0)?.distance ?? 0 > 10 })
        if case .closed(let reasons) = new.add(bridge[bridge.count / 2], within: 30) {
            #expect(!reasons.isEmpty)
        } else {
            Issue.record("The closed bridge could be chosen")
        }
    }

    /// Beside every closed stretch, the way to the trail is to a part that is not closed.
    @Test func offTheTrailNeverPointsToAClosedPart() async throws {
        let hikes = try await Self.shut()
        for hike in hikes where hike.access.status == .partlyClosed {
            let graph = TrailGraph(hike: hike)
            for place in hike.lines(.closed).flatMap(\.self) {
                var tracker = HikeTracker(graph: graph, startedAt: 0)
                tracker.ingest(
                    GPSFix(t: 0, latitude: place.latitude + 0.0006, longitude: place.longitude, horizontalAccuracy: 5))
                let near = try #require(tracker.nearest)
                #expect(tracker.hasOpenTrail)
                #expect(!graph.isClosed(at: near))
            }
        }
    }

    /// Only a hike with one way to walk it tells how far it still is. A trail system never does: its total is no walk.
    @Test func hikesWithOneWayToWalkThemHaveACourse() async throws {
        var found: Set<String> = []
        for hike in try await Self.network.value.hikes {
            guard let course = hike.course else { continue }
            let walk = try #require(hike.walk)
            #expect(walk.kind != .around && hike.shape != .network, "\(hike.id)")
            #expect(abs(course.total - walk.miles * 1609.344) < 1, "\(hike.id)")
            found.insert(hike.id)
            // Walked from its beginning to its end, and the other way round, it counts down without a jump.
            for line in [course.path.points, course.path.points.reversed()] {
                var tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0, course: course)
                var left: [Double] = []
                let length = min(course.length, 6000)
                for (second, offset) in stride(from: 0, through: length, by: 3).enumerated() {
                    let place = TrailGraph.Edge(line).point(at: offset)
                    let out = 5 * sin(Double(second) * 0.7) / 111_195
                    tracker.ingest(
                        GPSFix(
                            t: Double(second), latitude: place.latitude + out, longitude: place.longitude,
                            horizontalAccuracy: 5, speed: 3))
                    if case .on(let place) = tracker.onRoute { left.append(place.left) }
                }
                #expect(left.count > Int(length / 3) - 30, "\(hike.id)")
                #expect(zip(left, left.dropFirst()).allSatisfy { abs($1 - $0) <= 130 }, "\(hike.id)")
                #expect(abs(left[0] - course.total) < 30, "\(hike.id): \(left[0])")
                #expect(abs((left.last ?? 0) - (course.length - length) * course.scale) < 40, "\(hike.id)")
            }
        }
        // Which ones they are changes with the data. The UI tests walk the one named here.
        #expect(found.count >= 8 && found.contains("cedar-run-nature-trail"), "\(found.sorted())")
    }

    /// Wherever the hiker taps, the trails there are joined around that place, with the next region's and all closures.
    @Test func theTrailsAroundAPlaceAreAllThere() async throws {
        let edition = try await Self.edition.value
        let hike = try #require(edition.outline("cedar-run-nature-trail"))
        let place = try #require(hike.mark)
        #expect(edition.nearestTrail(to: place, within: 200)?.hike != nil)
        #expect(edition.nearestTrail(to: Coordinate(latitude: 44.5, longitude: -87), within: 500) == nil)
        let near = try await edition.network(around: place, within: 8_000)
        let ids = Set(near.hikes.map(\.id))
        #expect(ids.contains(hike.id))
        // By the full lines, and well inside of the edge, as the outlines are a little beside them.
        for other in try await edition.hikes(in: "northeast-michigan")
        where other.lines.contains(where: { place.distance(to: $0) < 7_500 }) {
            #expect(ids.contains(other.id), "\(other.id)")
        }
        #expect(near.hikes.allSatisfy { $0.lines.contains { place.distance(to: $0) < 8_500 } })
    }
}
