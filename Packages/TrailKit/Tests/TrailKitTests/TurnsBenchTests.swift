import Foundation
import Testing
import WaterKit

@testable import TrailKit

// Turns on the published trails: every walk to follow, and routes built between places that are drawn by lot. They are walked
// with made-up GPS, which is out for a while to one side and then to another, as a real one is, and what is told is held
// against the lines as they were published, by a way of its own. They are still no real hikes.
//
// A few of them run with every test. For all of them, and for the table:
//
//     TRAILGOOD_BENCH=1 swift test -Xswiftc -O --filter TurnsBenchTests

private let folder = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../../Pack/Trails", directoryHint: .isDirectory).standardizedFileURL
private let isLong = ProcessInfo.processInfo.environment["TRAILGOOD_BENCH"] != nil

private struct Walked: Sendable {
    var name: String
    var course: RouteCourse
    var turns: Turns
    /// All near it, as they were published.
    var trails: [[Coordinate]]
    var closed: [[Coordinate]]
}

/// What came of walking.
private struct Tally: Sendable {
    var junctions = 0
    var inTime = 0
    var late = 0
    var missed = 0
    var twice = 0
    /// Told where no such turn comes next.
    var elsewhere = 0
    /// Told the wrong hand, or perhaps.
    var wrong = 0
    var unsure = 0
    var look = 0
    /// How often a word was on the screen, and how often it was not that of the next turn.
    var shown = 0
    var shownElsewhere = 0
    var meters = 0.0
    var examples: [String] = []

    static func + (a: Tally, b: Tally) -> Tally {
        Tally(
            junctions: a.junctions + b.junctions, inTime: a.inTime + b.inTime, late: a.late + b.late,
            missed: a.missed + b.missed, twice: a.twice + b.twice, elsewhere: a.elsewhere + b.elsewhere,
            wrong: a.wrong + b.wrong, unsure: a.unsure + b.unsure, look: a.look + b.look,
            shown: a.shown + b.shown, shownElsewhere: a.shownElsewhere + b.shownElsewhere,
            meters: a.meters + b.meters, examples: a.examples + b.examples)
    }
}

/// Whether a word is right at a place, straight from the published lines.
private struct Judge {
    let walk: TrailGraph.Edge
    let trails: [[Coordinate]]

    enum Verdict {
        case right
        /// 80 ft out it is right, and 130 ft out it isn't, or the other way.
        case unsure
        case wrong
    }

    /// Where lines go into a circle or out of it. Only those that come close to its middle.
    private func crossings(_ middle: Coordinate, _ reach: Double) -> [Coordinate] {
        var found: [Coordinate] = []
        for line in trails {
            var (inside, least): ([Coordinate], Double) = ([], .infinity)
            var before: Coordinate?
            func finish() {
                if least <= 15 { found += inside }
                (inside, least) = ([], .infinity)
            }
            for (a, b) in zip(line, line.dropFirst()) {
                guard middle.distance(to: [a, b]) <= reach else {
                    finish()
                    before = nil
                    continue
                }
                let steps = max(Int(a.distance(to: b)), 1)
                for step in 0...steps {
                    let share = Double(step) / Double(steps)
                    let place = Coordinate(
                        latitude: a.latitude + share * (b.latitude - a.latitude),
                        longitude: a.longitude + share * (b.longitude - a.longitude))
                    let distance = place.distance(to: middle)
                    let isInside = distance <= reach
                    if let before, (before.distance(to: middle) <= reach) != isInside { inside.append(place) }
                    least = min(least, distance)
                    if !isInside, before.map({ $0.distance(to: middle) <= reach }) ?? false { finish() }
                    before = place
                }
            }
            finish()
        }
        return found
    }

    /// - Parameter offset: Of the junction, along the walk as it is walked.
    func sights(at offset: Double, _ middle: Coordinate) -> [(on: Double, others: [Double])] {
        /// Where the walk comes into a circle and leaves it, by going along it.
        func border(_ reach: Double, _ step: Double) -> Coordinate {
            var place = offset
            while (0...walk.length).contains(place), walk.point(at: place).distance(to: middle) < reach {
                place += step
            }
            return walk.point(at: min(max(place, 0), walk.length))
        }
        func angles(_ reach: Double) -> (on: Double, others: [Double]) {
            let (start, end) = (border(reach, -1), border(reach, 1))
            let comes = start.bearing(to: middle)
            return (
                TrailGraph.turn(from: comes, to: middle.bearing(to: end)),
                crossings(middle, reach).filter {
                    $0.distance(to: end) > 0.45 * reach && $0.distance(to: start) > 0.45 * reach
                }
                .map { TrailGraph.turn(from: comes, to: middle.bearing(to: $0)) }
            )
        }
        return [25.0, 40].map(angles)
    }

    func judge(_ way: Turns.Way, at offset: Double, _ middle: Coordinate) -> Verdict {
        /// Who does what the word says goes on along the walk, and on no other trail.
        func fits(_ sight: (on: Double, others: [Double])) -> Bool {
            let (on, others) = (sight.on, sight.others.filter { abs($0) < 150 })
            switch way {
            case .left: return on < -25 && !others.contains { $0 < -25 }
            case .right: return on > 25 && !others.contains { $0 > 25 }
            case .keepLeft: return abs(on) < 65 && !others.contains { $0 < on && $0 > -110 }
            case .keepRight: return abs(on) < 65 && !others.contains { $0 > on && $0 < 110 }
            case .straight: return abs(on) < 30 && !others.contains { abs($0) < 25 }
            case .around, .look: return true
            }
        }
        if way == .around {
            return walk.point(at: offset - 25).distance(to: walk.point(at: offset + 25)) < 8 ? .right : .wrong
        }
        let fitting = sights(at: offset, middle).count(where: fits)
        return fitting == 2 ? .right : fitting == 1 ? .unsure : .wrong
    }
}

struct TurnsBenchTests {
    private static let edition = Task {
        let library = Library.inApp(root: try temporaryFolder().appending(path: "Library"), bundle: folder).library
        return try await library.open(isHiking: false)
    }

    /// Each value on its own core, but never all of them.
    private static func each<In: Sendable, Out: Sendable>(
        _ values: [In], _ work: @escaping @Sendable (In) async throws -> Out
    ) async throws -> [Out] {
        try await withThrowingTaskGroup(of: (Int, Out).self) { group in
            var found: [Int: Out] = [:]
            var next = 0
            func add() {
                guard next < values.count else { return }
                let i = next
                next += 1
                group.addTask { (i, try await work(values[i])) }
            }
            for _ in 0..<6 { add() }
            while let (i, out) = try await group.next() {
                found[i] = out
                add()
            }
            return values.indices.compactMap { found[$0] }
        }
    }

    private static func walked(_ name: String, _ course: RouteCourse, _ edition: Edition) async throws -> Walked {
        let turns = try await edition.turns(along: course)
        let corridor = Corridor([course.path.points], size: Turns.corridor)
        let near = Set(edition.hikes.filter { $0.lines.contains(where: corridor.meets) }.map(\.id))
        let hikes = try await edition.inFull(near)
        let around = Bounds(course.path.points)
        func here(_ lines: [[Coordinate]]) -> [[Coordinate]] {
            lines.filter { around.meets(Bounds($0), margin: 200) && corridor.meets($0) }
        }
        return Walked(
            name: name, course: course, turns: turns, trails: hikes.flatMap { here($0.lines) },
            closed: hikes.flatMap { here($0.isShut ? $0.lines : $0.lines(.closed)) })
    }

    /// Every hike with only one way to walk it.
    private static func hikes(_ regions: [Region.ID]) async throws -> [Walked] {
        let edition = try await edition.value
        var all: [(String, RouteCourse)] = []
        for region in regions {
            all += try await edition.hikes(in: region).compactMap { hike in
                guard hike.givesDirections, let course = hike.course else { return nil }
                return (hike.id, course)
            }
        }
        return try await each(all) { try await walked($0.0, $0.1, edition) }
    }

    /// Routes from one place on a trail over one or two others.
    private static func routes(_ count: Int, _ regions: [Region.ID]) async throws -> [Walked] {
        let edition = try await edition.value
        let found = try await each(Array(regions.enumerated())) { index, region -> [(String, RouteCourse)] in
            let network = TrailNetwork(hikes: try await edition.hikes(in: region))
            var dice = Dice(1000 + index)
            var routes: [(String, RouteCourse)] = []
            // Where trails meet, most of all.
            let nodes = network.graph.leaving.indices.filter { network.graph.leaving[$0].count >= 3 }
            guard !nodes.isEmpty else { return [] }
            for _ in 0..<count * 8 where routes.count < count {
                let node = nodes[min(Int(dice.share() * Double(nodes.count)), nodes.count - 1)]
                let edge = network.graph.edges[network.graph.leaving[node][0].edge]
                let middle = edge.point(at: edge.length * dice.share())
                var builder = RouteBuilder(network: network)
                guard builder.add(middle, within: 50) == nil else { continue }
                for _ in 0..<Int(dice.between(1, 3.99)) {
                    let place = Coordinate(
                        latitude: middle.latitude + dice.normal() * 0.012,
                        longitude: middle.longitude + dice.normal() * 0.016)
                    _ = builder.add(place, within: 600)
                }
                guard builder.isRoute, builder.length > 600, builder.length < 25_000 else { continue }
                var shape = RouteCourse.Kind.oneWay
                if dice.share() < 0.7, builder.lengthOfLoop != nil {
                    builder.closeLoop()
                    shape = .loop
                } else if dice.share() < 0.5, builder.lengthThereAndBack != nil {
                    builder.goBack()
                    shape = .thereAndBack
                }
                if let course = RouteCourse(builder.line, kind: shape) {
                    routes.append(("\(region)-\(routes.count)", course))
                }
            }
            return routes
        }
        return try await each(found.flatMap(\.self)) { try await walked($0.0, $0.1, edition) }
    }

    /// - Parameter noise: How far GPS is out most of the time, m.
    private static func walk(_ walked: Walked, noise: Double, isForward: Bool, from share: Double, _ dice: inout Dice)
        -> Tally
    {
        var walker = TurnWalker(walked.course, walked.turns, trails: walked.trails, closed: walked.closed)
        let length = walked.course.length
        let drawn = isForward ? walked.course.path.points : walked.course.path.points.reversed()
        let begin = walked.course.isClosed && walked.course.kind == .loop ? share * length : 0
        let edge = TrailGraph.Edge(drawn)
        let line =
            begin > 0
            ? TrailGraph.Edge(edge.part(from: begin, to: length) + edge.part(from: 0, to: begin).dropFirst()) : edge
        let speed = dice.between(0.9, 1.7)
        // Out for some 30 s to the same side.
        let every = 2.0
        let stay = exp(-every / 30)
        var (east, north) = (dice.normal() * noise * 0.7, dice.normal() * noise * 0.7)
        let narrow = cos(drawn[0].latitude * .pi / 180)
        var told: [(TurnWalker.Told, Double)] = []
        var shown: [(Double, NextTurn)] = []
        for offset in stride(from: 0, through: line.length, by: speed * every) {
            let push = (1 - stay * stay).squareRoot() * noise * 0.7
            (east, north) = (east * stay + push * dice.normal(), north * stay + push * dice.normal())
            let place = line.point(at: offset)
            let seen = Coordinate(
                latitude: place.latitude + (north + dice.normal()) / 111_195,
                longitude: place.longitude + (east + dice.normal()) / 111_195 / narrow)
            let before = walker.told.count
            walker.fix(
                at: seen, really: place, speed: speed, accuracy: max(noise * dice.between(0.8, 1.2), 4))
            walker.time += every - 1
            if let next = walker.guide.next { shown.append((offset, next)) }
            if walker.told.count > before { told.append((walker.told[before], offset)) }
        }

        var tally = Tally(meters: line.length)
        let judge = Judge(walk: line, trails: walked.trails)
        let list = isForward || walked.course.kind == .thereAndBack ? walked.turns.forward : walked.turns.backward
        // Where each really is on this walk, but for those at its ends.
        let all = list.compactMap { junction -> (offset: Double, way: Turns.Way, times: Int)? in
            guard let way = junction.way else { return nil }
            var offset = (junction.from + junction.to) / 2 - begin
            if walked.course.isClosed, offset < 0 { offset += length }
            return (offset, way, 0)
        }.sorted { $0.offset < $1.offset }
        var really = all.filter { $0.offset > 100 && $0.offset < length - 40 }
        tally.junctions = really.count
        for (one, offset) in told {
            let next = really.indices.filter { really[$0].offset > offset - 25 && really[$0].offset < offset + 200 }
                .filter {
                    line.point(at: really[$0].offset).distance(to: one.place) < 30
                        && (really[$0].way == one.way || one.way == .look)
                }
                .min { (really[$0].times, really[$0].offset) < (really[$1].times, really[$1].offset) }
            guard let next else {
                // Near its beginning or end it can be one of those left out.
                if offset < 100 || offset > length - 250 { continue }
                tally.elsewhere += 1
                tally.examples.append(
                    "\(walked.name) ELSEWHERE \(one.way) at \(Int(offset)) fwd \(isForward) begin \(Int(begin)) \(one.place)"
                )
                continue
            }
            really[next].times += 1
            if really[next].times > 1 {
                tally.twice += 1
                tally.examples.append(
                    "\(walked.name) TWICE \(one.way) at \(Int(offset)) fwd \(isForward) begin \(Int(begin)) \(one.place) of \(Int(really[next].offset))"
                )
                continue
            }
            if one.way == .look { tally.look += 1 }
            let verdict = judge.judge(one.way, at: really[next].offset, one.place)
            if verdict != .right {
                if verdict == .wrong { tally.wrong += 1 } else { tally.unsure += 1 }
                tally.examples.append(
                    "\(walked.name) \(verdict) \(one.way) at \(Int(offset)) fwd \(isForward) begin \(Int(begin)) \(one.place) \(judge.sights(at: really[next].offset, one.place))"
                )
            }
            if really[next].offset - offset >= 10 {
                tally.inTime += 1
            } else {
                tally.late += 1
            }
        }
        for one in really where one.times == 0 {
            tally.missed += 1
            tally.examples.append(
                "\(walked.name) MISSED \(one.way) at \(Int(one.offset)) fwd \(isForward) begin \(Int(begin)) \(line.point(at: one.offset)) length \(Int(length))"
            )
        }
        for (offset, next) in shown where offset > 100 && offset < length - 250 {
            tally.shown += 1
            // Not the next one, but for the last steps before it and the first ones after it.
            let isRight = (all + all.map { ($0.offset + length, $0.way, 0) }).contains {
                ($0.way == next.way || next.way == .look) && line.point(at: $0.offset).distance(to: next.place) < 30
                    && $0.offset > offset - 40
                    && !all.contains { [here = $0.offset] in $0.offset > offset + 40 && $0.offset < here - 40 }
            }
            if !isRight {
                if tally.shownElsewhere == 0 {
                    tally.examples.append(
                        "\(walked.name) SHOWN \(next.way) at \(Int(offset)) fwd \(isForward) begin \(Int(begin)) \(next.place) in \(Int(next.distance)) of \(all.filter { $0.offset > offset - 50 }.prefix(3).map { "\($0.way) \(Int($0.offset))" }) length \(Int(length))"
                    )
                }
                tally.shownElsewhere += 1
            }
        }
        return tally
    }

    @Test(.enabled(if: isLong && FileManager.default.fileExists(atPath: folder.path))) func theTable() async throws {
        let clock = ContinuousClock()
        var last = clock.now
        func lap(_ what: String) {
            print("BENCH time \(what): \(last.duration(to: clock.now))")
            last = clock.now
        }
        let regions = try await Self.edition.value.regions.map(\.id)
        let hikes = try await Self.hikes(regions)
        lap("hikes")
        let routes = try await Self.routes(400 / regions.count + 1, regions)
        lap("routes")
        for (name, walks) in [("hikes", hikes), ("routes", routes)] {
            let miles = walks.reduce(0) { $0 + $1.course.length } / 1609.344
            var ways: [Turns.Way?: Int] = [:]
            for junction in walks.flatMap(\.turns.forward) { ways[junction.way, default: 0] += 1 }
            let told = walks.reduce(0) { $0 + $1.turns.forward.count { $0.way != nil } }
            print(
                "BENCH \(name): \(walks.count) walks, \(Int(miles)) miles, \(told) turns, \(Double(told) / miles) a mile"
            )
            print(
                "BENCH   "
                    + ways.map { "\($0.key.map { "\($0)" } ?? "quiet") \($0.value)" }.sorted().joined(separator: ", "))
            for walk in walks.sorted(by: { Self.density($0) > Self.density($1) }).prefix(12) {
                print("BENCH   dense \(walk.name) \(Self.density(walk)) a mile of \(walk.course.length / 1609.344)")
            }
        }
        try Self.save(hikes + routes)
        lap("lists")
        for noise in [5.0, 15, 30] {
            let runs = (hikes + routes).enumerated().map { ($0.offset, $0.element) }.filter {
                $0.1.turns.forward.count > 0
            }
            let tallies = try await Self.each(runs) { index, walked in
                var dice = Dice(index * 7 + Int(noise))
                // One way or the other.
                return Self.walk(
                    walked, noise: noise, isForward: walked.course.kind == .thereAndBack || dice.share() < 0.5,
                    from: dice.share() < 0.5 ? 0 : dice.share(), &dice)
            }
            let all = tallies.reduce(Tally(), +)
            print(
                "BENCH noise \(noise): \(Int(all.meters / 1609.344)) miles, \(all.junctions) turns, in time \(all.inTime), late \(all.late), missed \(all.missed), twice \(all.twice), elsewhere \(all.elsewhere), wrong \(all.wrong), unsure \(all.unsure), look \(all.look), on the screen \(all.shown), not the next one \(all.shownElsewhere)"
            )
            for example in all.examples { print("BENCH   \(example)") }
            lap("noise \(noise)")
        }
    }

    /// A few of them with every test.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: folder.path))) func neverTheWrongHand() async throws {
        let region = ["northeast-michigan"]
        let walks =
            try await Self.hikes(region).filter { $0.turns.forward.count > 2 }.prefix(15) + Self.routes(10, region)
        let tallies = try await Self.each(Array(walks.enumerated())) { index, walked in
            var dice = Dice(index)
            return Self.walk(
                walked, noise: index.isMultiple(of: 2) ? 5 : 15,
                isForward: walked.course.kind == .thereAndBack || dice.share() < 0.5, from: 0, &dice)
        }
        let all = tallies.reduce(Tally(), +)
        let what = all.examples.joined(separator: "\n")
        #expect(all.junctions > 50 && all.wrong == 0, "\(what)")
        #expect(Double(all.inTime + all.late) > 0.9 * Double(all.junctions), "\(what)")
        #expect(all.elsewhere + all.twice <= all.junctions / 50, "\(what)")
    }

    private static func density(_ walk: Walked) -> Double {
        Double(walk.turns.forward.count { $0.way != nil }) / (max(walk.course.length, 1609.344) / 1609.344)
    }

    /// For drawings, into the package's build folder.
    private static func save(_ walks: [Walked]) throws {
        func points(_ line: [Coordinate]) -> [[Double]] { line.map { [$0.longitude, $0.latitude] } }
        let all: [[String: Any]] = walks.map { walk in
            [
                "name": walk.name, "line": points(walk.course.path.points), "trails": walk.trails.map(points),
                "closed": walk.closed.map(points), "density": density(walk),
                "turns": walk.turns.forward.map {
                    [
                        "way": $0.way.map { "\($0)" } ?? "quiet", "at": [$0.place.longitude, $0.place.latitude],
                        "from": $0.from, "to": $0.to, "onto": $0.onto ?? "", "comes": $0.comes, "leaves": $0.leaves,
                    ] as [String: Any]
                },
            ]
        }
        let file = folder.appending(path: "../../Packages/TrailKit/.build/turns.json").standardizedFileURL
        try JSONSerialization.data(withJSONObject: all).write(to: file)
    }
}
