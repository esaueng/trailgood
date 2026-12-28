import Foundation
import Testing
import WaterKit

@testable import TrailKit

// Made-up hikers, each with hikes of their own, to compare what the app says with what comes. They are not made the way
// the app thinks: their speed follows Tobler's curve, they get tired, have good and bad days, stop for a lunch or not,
// and GPS and heights are out as on a phone. They are still no real hikers.
//
// Ten of them run with every test. For the table, with others than those the numbers in `PersonalPace` were found with:
//
//     TRAILGOOD_BENCH=200 swift test -Xswiftc -O --filter PaceBenchTests

/// The same numbers every time.
struct Dice {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 0xD1B5_4A32_D192_ED03 }

    mutating func share() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    mutating func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * share() }
    /// Around 0, most within 1.
    mutating func normal() -> Double { (-2 * log(max(share(), 1e-12))).squareRoot() * cos(2 * .pi * share()) }
}

struct MadeUpHiker {
    /// On level ground, m/s.
    var speed: Double
    /// How much hills slow them down.
    var steepness: Double
    var daily: Double
    var tiring: Double
    /// Short stops in an hour, and how likely a lunch is.
    var stops: Double
    var lunch: Double

    init(_ dice: inout Dice, speed typical: Double) {
        speed = typical * exp(0.2 * dice.normal())
        steepness = dice.between(2.5, 4.5)
        daily = dice.between(0.05, 0.14)
        tiring = dice.between(0, 0.03)
        stops = dice.between(0.3, 2.5)
        lunch = dice.between(0.2, 1)
    }
}

/// A walk with hills, along a line that winds a little.
struct MadeUpWalk {
    let line: [Coordinate]
    let edge: TrailGraph.Edge
    let kind: RouteCourse.Kind
    /// Of each wave: how high, m, how long, m, and where it begins.
    private let waves: [(height: Double, length: Double, start: Double)]

    init(_ dice: inout Dice, length: Double, hills: Double) {
        let isBack = dice.share() < 0.5
        let out = isBack ? length / 2 : length
        let points = stride(from: 0, through: out, by: 40).map { at($0, 60 * sin($0 / 300)) }
        line = isBack ? points + points.reversed().dropFirst() : points
        kind = isBack ? .thereAndBack : .oneWay
        edge = TrailGraph.Edge(line)
        waves = [3000.0, 1100, 500].map { ($0 * hills / 6 * dice.between(0.4, 1.4), $0, dice.between(0, 6.28)) }
    }

    /// Once, also when it is walked there and back.
    var trail: [Coordinate] { kind == .thereAndBack ? edge.part(from: 0, to: edge.length / 2) : line }

    func height(_ offset: Double) -> Double {
        let place = kind == .thereAndBack ? min(offset, edge.length - offset) : offset
        return waves.reduce(200) { $0 + $1.height / 2 * sin(place * 2 * .pi / $1.length + $1.start) }
    }

    func climb(_ from: Double, _ to: Double) -> Climb {
        var sum = Climb(up: 0, down: 0)
        var last = height(from)
        for place in Array(stride(from: from + 30, to: to, by: 30)) + [to] {
            let next = height(place)
            sum = sum + Climb(up: max(next - last, 0), down: max(last - next, 0))
            last = next
        }
        return sum
    }

    var walk: Hike.Walk {
        .init(kind: .nearLoop, miles: edge.length / 1609.344, climbFeet: climb(0, edge.length).up / 0.3048)
    }
}

/// What came of a hike: its fixes, when it was at each part of the way, and when it was over.
struct MadeUpHike {
    var fixes: [GPSFix] = []
    var quarters: [Double] = []
    var end = 0.0

    /// - Parameter every: Seconds from fix to fix. More than one is quicker, and what comes out is much the same.
    init(_ hiker: MadeUpHiker, on walk: MadeUpWalk, _ dice: inout Dice, from start: Double, every: Int) {
        let length = walk.edge.length
        let day = exp(hiker.daily * dice.normal())
        var (t, offset, sway) = (start, 0.0, 0.0)
        var (east, north, up) = (0.0, 0.0, 4 * dice.normal())
        let accuracy = dice.between(3, 9)
        var rest = 0.0
        let lunchAt = length > 7000 && dice.share() < hiker.lunch ? dice.between(0.35, 0.65) * length : .infinity
        var hadLunch = false
        while offset < length {
            t += 1
            sway += -sway / 600 + 0.08 * (2.0 / 600).squareRoot() * dice.normal()
            var speed = 0.0
            if rest > 0 {
                rest -= 1
            } else {
                let grade = (walk.height(min(offset + 5, length)) - walk.height(max(offset - 5, 0))) / 10
                let hill = exp(-hiker.steepness * (abs(grade + 0.05) - 0.05))
                let tired = 1 - hiker.tiring * (t - start) / 3600
                speed = max(hiker.speed * hill * day * exp(sway) * tired, 0.2)
                if dice.share() < hiker.stops / 3600 { rest = min(150 * exp(0.8 * dice.normal()), 1200) }
                if offset > lunchAt, !hadLunch { (hadLunch, rest) = (true, dice.between(900, 2400)) }
            }
            offset += speed
            while quarters.count < 3, offset >= length * Double(quarters.count + 1) / 4 { quarters.append(t) }
            // Places and heights are out for a while the same way.
            east += -east / 40 + accuracy / 2 * (2.0 / 40).squareRoot() * dice.normal()
            north += -north / 40 + accuracy / 2 * (2.0 / 40).squareRoot() * dice.normal()
            up += -up / 900 + 4 * (2.0 / 900).squareRoot() * dice.normal()
            guard Int(t - start) % every == 0 || offset >= length else { continue }
            let place = walk.edge.point(at: min(offset, length))
            fixes.append(
                GPSFix(
                    t: t, latitude: place.latitude + north / 111_195, longitude: place.longitude + east / 78_600,
                    altitude: walk.height(min(offset, length)) + up + 0.5 * dice.normal(), horizontalAccuracy: accuracy,
                    verticalAccuracy: 6, speed: abs(speed + (rest > 0 ? 0.08 : 0.12) * dice.normal())))
        }
        end = t
    }
}

/// How far out what was said is, over many hikes.
struct Errors {
    var errors: [Double] = []
    var actual: [Double] = []
    var inside = 0
    var late = 0

    mutating func note(_ said: Double, _ forecast: TimeForecast?, was actual: Double) {
        errors.append(said - actual)
        self.actual.append(actual)
        guard let forecast else { return }
        if (forecast.shortest...forecast.longest).contains(actual) { inside += 1 }
        if actual > forecast.longest { late += 1 }
    }
    static func + (a: Errors, b: Errors) -> Errors {
        var sum = a
        sum.errors += b.errors
        sum.actual += b.actual
        sum.inside += b.inside
        sum.late += b.late
        return sum
    }
    /// Minutes.
    var mean: Double { errors.reduce(0) { $0 + abs($1) } / Double(errors.count) / 60 }
    var bias: Double { errors.reduce(0, +) / Double(errors.count) / 60 }
    var share: Double { Double(inside) / Double(errors.count) }
    var lateShare: Double { Double(late) / Double(errors.count) }
}

struct Bench: Sendable {
    /// So many hikes learned from.
    static let known = [0, 1, 2, 3, 5, 8]
    static let moments = ["before", "25 %", "50 %", "75 %"]
    enum Heights: String, CaseIterable, Sendable { case none, total, profile }

    struct Row: Hashable, Sendable {
        /// Nil is today's rule.
        var known: Int?
        var moment: Int
    }

    /// One hiker: eight hikes to learn from, and two more to see.
    static func run(_ seed: Int, heights: Heights, speed: Double, known: [Int], every: Int) -> [Row: Errors] {
        var dice = Dice(seed)
        let hiker = MadeUpHiker(&dice, speed: speed)
        func newWalk() -> MadeUpWalk {
            MadeUpWalk(&dice, length: dice.between(2500, 14000), hills: dice.share() < 0.5 ? 0.04 : 0.14)
        }
        let store = HikeStore(root: .temporaryDirectory)
        var efforts: [HikeEffort] = []
        for i in 0..<(known.last ?? 0) {
            let walk = newWalk()
            let start = Double(i) * 9 * 86400
            let hike = MadeUpHike(hiker, on: walk, &dice, from: start, every: every)
            var recording = HikeRecording(hike: testHike(), startedAt: start)
            recording.endedAt = hike.end
            efforts.append(store.effort(of: recording, hike.fixes))
        }
        var rows: [Row: Errors] = [:]
        for _ in 0..<2 {
            let walk = newWalk()
            let hike = MadeUpHike(hiker, on: walk, &dice, from: 0, every: every)
            let graph = TrailGraph(lines: [walk.trail])
            func follow(_ pace: PersonalPace, _ course: RouteCourse, _ known: Int?) {
                func note(_ moment: Int, _ forecast: TimeForecast?, was actual: Double) {
                    guard let forecast else { return }
                    rows[Row(known: known, moment: moment), default: Errors()]
                        .note(forecast.time, known == nil ? nil : forecast, was: actual)
                }
                note(0, course.forecast(for: pace), was: hike.end)
                var tracker = HikeTracker(graph: graph, startedAt: 0, course: course, pace: pace)
                var next = 0
                for fix in hike.fixes {
                    tracker.ingest(fix)
                    guard next < 3, fix.t >= hike.quarters[next] else { continue }
                    if case .on(let place) = tracker.onRoute { note(next + 1, place.forecast, was: hike.end - fix.t) }
                    next += 1
                    if next == 3 { break }
                }
            }
            guard let today = RouteCourse(walk.line, kind: walk.kind, walk: heights == .none ? nil : walk.walk) else {
                continue
            }
            follow(.rule, today, nil)
            var course = today
            if heights == .profile { course.climbBetween = { walk.climb($0, $1) } }
            for count in known { follow(PaceLearner.learn(from: Array(efforts.prefix(count))), course, count) }
        }
        return rows
    }

    static func run(
        _ seeds: Range<Int>, heights: Heights, speed: Double, known: [Int] = known, every: Int = 1
    ) async -> [Row: Errors] {
        await withTaskGroup(of: [Row: Errors].self) { group in
            var seeds = seeds.makeIterator()
            // Others work on this computer too.
            for _ in 0..<4 {
                if let seed = seeds.next() {
                    group.addTask { run(seed, heights: heights, speed: speed, known: known, every: every) }
                }
            }
            var all: [Row: Errors] = [:]
            for await rows in group {
                all.merge(rows, uniquingKeysWith: +)
                if let seed = seeds.next() {
                    group.addTask { run(seed, heights: heights, speed: speed, known: known, every: every) }
                }
            }
            return all
        }
    }

    static func table(_ rows: [Row: Errors]) -> String {
        func number(_ value: Double) -> String { String(format: "%.1f", value) }
        var text = "| Hikes learned from | " + moments.joined(separator: " | ") + " |\n|---|---|---|---|---|\n"
        for count in [nil] + known.map(Optional.some) {
            let cells = moments.indices.map { moment -> String in
                guard let e = rows[Row(known: count, moment: moment)] else { return "–" }
                let range =
                    count == nil
                    ? "" : ", \(Int((e.share * 100).rounded())) % (\(Int((e.lateShare * 100).rounded())) % later)"
                return "\(number(e.mean)), \(e.bias < 0 ? "" : "+")\(number(e.bias))\(range)"
            }
            text += "| \(count.map(String.init) ?? "Today's rule") | \(cells.joined(separator: " | ")) |\n"
        }
        return text
    }
}

struct PaceBenchTests {
    private static func setting(_ name: String) -> String? { ProcessInfo.processInfo.environment["TRAILGOOD_\(name)"] }
    private static let size = setting("BENCH").flatMap(Int.init)
    private static let first = setting("BENCH_FROM").flatMap(Int.init) ?? 10_000
    /// On the whole a hiker who does 1.05 m/s on level ground takes as long as the rule says, breaks and all. So it isn't
    /// beaten only by being for others.
    private static let speed = setting("BENCH_SPEED").flatMap(Double.init) ?? 1.05

    /// Mean error and bias in minutes, how often the truth is in the range, and how often it is later than that.
    @Test(.enabled(if: size != nil, "set TRAILGOOD_BENCH"), arguments: Bench.Heights.allCases)
    func table(heights: Bench.Heights) async {
        let hikers = Self.first..<(Self.first + (Self.size ?? 0))
        let rows = await Bench.run(hikers, heights: heights, speed: Self.speed)
        print("BENCH heights: \(heights), typical speed \(Self.speed) m/s\n\(Bench.table(rows))")
    }

    @Test func knowsAHikerBetterThanTheRule() async throws {
        let rows = await Bench.run(0..<10, heights: .total, speed: Self.speed, known: [0, 2, 5], every: 4)
        for moment in Bench.moments.indices {
            func row(_ known: Int?) throws -> Errors { try #require(rows[Bench.Row(known: known, moment: moment)]) }
            let today = try row(nil)
            #expect(today.errors.count == 20)
            #expect(try row(0).mean <= today.mean * 1.01, "With no hikes it is as good as today")
            #expect(try row(2).mean < today.mean * 1.05, "\(moment)")
            let own = try row(5)
            #expect(own.mean < today.mean * (moment < 3 ? 0.85 : 1), "\(moment): \(own.mean)")
            #expect((0.7...1).contains(own.share) && own.lateShare <= 0.2, "\(moment): \(own.share)")
        }
    }
}
