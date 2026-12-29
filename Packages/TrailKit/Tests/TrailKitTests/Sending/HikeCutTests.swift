import CryptoKit
import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// Numbers that look random and are the same in every run.
struct SeededDice: RandomNumberGenerator {
    var state: UInt64

    init(_ seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A hike made up from corners, metres east and north, with a fix each second.
struct PacedWalk {
    var fixes: [GPSFix] = []
    var time = 0.0
    private var here = (0.0, 0.0)

    init(from start: (Double, Double) = (0, 0)) { here = start }

    mutating func go(to corners: (Double, Double)..., speed: Double = 1.4, accuracy: Double = 5) {
        for corner in corners {
            let length = hypot(corner.0 - here.0, corner.1 - here.1)
            let seconds = max(Int((length / speed).rounded()), 1)
            for second in 1...seconds {
                let share = Double(second) / Double(seconds)
                fixes.append(
                    fix(
                        time + Double(second), here.0 + (corner.0 - here.0) * share,
                        here.1 + (corner.1 - here.1) * share,
                        accuracy: accuracy, speed: speed))
            }
            (time, here) = (time + Double(seconds), corner)
        }
    }

    /// A little about, as GPS does.
    mutating func stay(_ seconds: Int) {
        for second in 1...seconds {
            let turn = Double(second) / 20
            fixes.append(fix(time + Double(second), here.0 + 3 * sin(turn), here.1 + 3 * cos(turn), speed: 0))
        }
        time += Double(seconds)
    }

    /// Without GPS, or during a break.
    mutating func vanish(_ seconds: Double, to place: (Double, Double)? = nil) {
        time += seconds
        here = place ?? here
    }

    func saved(
        in store: HikeStore, of hike: Hike = testHike(), startedAt: Double = 0, pauses: [(Double, Double)] = []
    ) throws -> HikeRecording {
        var recording = HikeRecording(hike: hike, startedAt: startedAt)
        for (from, to) in pauses {
            recording.pause(at: from)
            recording.goOn(at: to)
        }
        try store.save(recording)
        let writer = try store.writer(for: recording)
        for fix in fixes {
            writer.append(
                RawFormat.GPSLine(
                    ts: fix.t, lat: fix.latitude, lon: fix.longitude, alt: 187, hacc: fix.horizontalAccuracy,
                    spd: fix.speed))
        }
        #expect(writer.flushAndWait())
        try store.close(recording)
        return try #require(store.saved(recording.id))
    }
}

struct HikeCutTests {
    private let secret = Data(repeating: 7, count: 32)

    private func cut(
        _ walk: PacedWalk, _ reach: HikeCut.Reach = .quarterMile, of hike: Hike = testHike(), startedAt: Double = 0,
        used: [Coordinate] = [], pauses: [(Double, Double)] = [], endedAt: Double? = nil, secret: Data? = nil
    ) throws -> HikeCut {
        let store = HikeStore(root: try temporaryFolder())
        var hike = try walk.saved(in: store, of: hike, startedAt: startedAt, pauses: pauses)
        if let endedAt { hike.endedAt = endedAt }
        return try store.cut(of: hike, leavingOut: reach, used: used, secret: secret ?? self.secret)
    }

    /// The nearest that anything sent comes to a place, m.
    private func nearest(_ cut: HikeCut, to east: Double, _ north: Double) -> Double {
        cut.line.pieces.map { at(east, north).distance(to: $0) }.min() ?? .infinity
    }

    private var long: PacedWalk {
        var walk = PacedWalk()
        walk.go(to: (3000, 0), (3000, 2000), (6000, 2000))
        return walk
    }

    // MARK: What is left out

    @Test(arguments: HikeCut.Reach.allCases)
    func leavesOutBothEnds(reach: HikeCut.Reach) throws {
        let cut = try cut(long, reach)
        #expect(cut.problem == nil)
        #expect(nearest(cut, to: 0, 0) >= reach.distance)
        #expect(nearest(cut, to: 6000, 2000) >= reach.distance)
        // And not much more than that.
        #expect(nearest(cut, to: 0, 0) <= reach.distance + 570)
        #expect(cut.circles.count == 2)
        #expect(cut.line.pieces.count == 1)
        // What is sent and what stays are all of the walk.
        #expect(abs(cut.line.length + cut.lengthHere - 8000) < 40)
    }

    @Test func leavesOutTheStartWhereverTheWalkComesByAgain() throws {
        var walk = PacedWalk()
        walk.go(to: (3000, 0), (3000, 200), (-3000, 200), (-3000, 3000))
        let cut = try cut(walk)
        #expect(nearest(cut, to: 0, 0) >= 402)
        // On both sides of it there is something left.
        #expect(cut.line.pieces.count == 2)
    }

    @Test func leavesOutAStraightWayPastTheStartThatHasNoPlaceNearIt() {
        // As with GPS that gives a place only once in a while.
        let walk = [[at(-3000, 10), at(3000, 10)]]
        let cut = HikeCut(walk, hiding: [.init(at: at(0, 0))], by: .quarterMile, used: [], secret: secret)
        #expect(cut.line.pieces.isEmpty)
        #expect(cut.problem == .tooShort)
    }

    @Test func leavesOutWhereTheHikerMayHaveBeenAtHome() throws {
        // Ten minutes in one place, a break of that length, and as long without GPS.
        for kind in 0..<3 {
            var walk = PacedWalk()
            walk.go(to: (4000, 0))
            let from = walk.time
            if kind == 0 { walk.stay(660) } else { walk.vanish(660) }
            let until = walk.time
            walk.go(to: (8000, 0))
            let cut = try cut(walk, pauses: kind == 1 ? [(from + 0.5, until - 0.5)] : [])
            #expect(nearest(cut, to: 4000, 0) >= 402, "\(kind)")
            #expect(cut.line.pieces.count == 2)
        }
    }

    @Test func aShortRestLeavesNoMark() throws {
        var walk = PacedWalk()
        walk.go(to: (4000, 0))
        let from = walk.time
        walk.vanish(300)
        let until = walk.time
        walk.go(to: (8000, 0))
        let rested = try cut(walk, pauses: [(from + 0.5, until - 0.5)])
        #expect(rested.line.pieces.count == 1)
        #expect(nearest(rested, to: 4000, 0) < 5)
        #expect(rested.circles.count == 2)
    }

    @Test func leavesOutBothEndsOfADrive() throws {
        var walk = PacedWalk()
        walk.go(to: (3000, 0))
        walk.go(to: (3000, 9000), speed: 16)
        walk.go(to: (6000, 9000))
        let cut = try cut(walk)
        #expect(cut.problem == nil)
        #expect(nearest(cut, to: 3000, 0) >= 402)
        #expect(nearest(cut, to: 3000, 9000) >= 402)
        #expect(nearest(cut, to: 3000, 4500) > 3000)
        #expect(cut.line.pieces.count == 2)
    }

    /// Of how many measured speeds one is missing: none, every other one, or all.
    private static let missing = [0, 2, 1]
    /// Seconds from fix to fix.
    private static let every = [1, 5, 10, 15, 30]

    /// The same walk with fewer fixes, or fewer speeds.
    private func thinned(_ walk: PacedWalk, every: Int, missing: Int, from first: Int = 0) -> PacedWalk {
        var walk = walk
        walk.fixes = walk.fixes.enumerated().filter { ($0.offset + first) % every == 0 }.map(\.element)
        for index in walk.fixes.indices where missing > 0 && index % missing == 0 { walk.fixes[index].speed = nil }
        return walk
    }

    /// Along a forest road: too slow for `HikeTracker` to call it a drive.
    @Test(arguments: [4.0, 5, 6.5], [600.0, 3000])
    func leavesOutASlowDrive(speed: Double, length: Double) throws {
        for missing in Self.missing {
            for every in Self.every {
                var walk = PacedWalk()
                walk.go(to: (3000, 0))
                walk.go(to: (3000, length), speed: speed)
                walk.go(to: (6000, length))
                let cut = try cut(thinned(walk, every: every, missing: missing))
                let what = "\(speed) \(length) \(missing) \(every)"
                #expect(cut.problem == nil, "\(what)")
                // Nothing of the drive, and both of its ends as far as chosen.
                #expect(nearest(cut, to: 3000, 0) >= 402, "\(what)")
                #expect(nearest(cut, to: 3000, length) >= 402, "\(what)")
                let isOnTheRoad = cut.line.pieces.joined().contains { place in
                    place.distance(to: [at(3000, 30), at(3000, length - 30)]) < 25
                }
                #expect(!isOnTheRoad, "\(what)")
                // The hiker sees all of it on the map. Without a measured speed the way of a hike doesn't have the drive anyway.
                #expect(missing > 0 || abs(cut.line.length + cut.lengthHere - 6000 - length) < 150, "\(what)")
            }
        }
    }

    /// A road through bends: so long is the way from one to the next, m, and so much of it goes ahead.
    struct Road { let bend, ahead: Double }
    /// In the first two the places are hardly further apart than those of a walk.
    private static let roads = [
        Road(bend: 25, ahead: 0.1), Road(bend: 25, ahead: 0.36), Road(bend: 50, ahead: 0.4),
        Road(bend: 100, ahead: 0.4),
        Road(bend: 150, ahead: 0.4),
    ]

    /// 600 m of road through bends, and only 60 to 240 m further. Where the fixes are too far apart to see the bends, only the measured
    /// speed shows it, and with one of those a minute the road has to be longer: a single one can be wrong.
    @Test(arguments: [4.0, 5, 6.5], roads)
    func leavesOutASlowDriveThroughBends(speed: Double, road: Road) {
        let bend = road.bend
        for missing in Self.missing {
            for every in Self.every where missing != 1 || speed >= 5 && Double(max(every, 10)) * speed < bend * 0.8 {
                for first in stride(from: 0, to: every, by: 4) {
                    var walk = PacedWalk()
                    // As fast as it is with whole seconds.
                    let speed = bend / (bend / speed).rounded()
                    walk.go(to: (1000, 0))
                    let from = walk.time
                    let bends = Int((every == 30 && missing == 2 ? 1500 : 600) / bend)
                    for index in 1...bends {
                        let north = index.isMultiple(of: 2) ? 0 : bend * (1 - road.ahead * road.ahead).squareRoot()
                        walk.go(to: (1000 + road.ahead * bend * Double(index), north), speed: speed)
                    }
                    let to = walk.time
                    walk.go(to: (3000, 0))
                    let fixes = thinned(walk, every: every, missing: missing, from: first).fixes
                    let rides = HikeCut.rides(in: fixes)
                    let what =
                        "\(speed) \(road) \(missing) \(every) \(first) \(rides.map { fixes[$0.lowerBound].t - from }) "
                    #expect(rides.count == 1, "\(what)")
                    // A circle hides what is close to its ends.
                    if let ride = rides.first {
                        let end = 1000 + road.ahead * bend * Double(bends)
                        let (first, last) = (fixes[ride.lowerBound], fixes[ride.upperBound])
                        #expect(first.t <= from || first.coordinate.distance(to: at(1000, 0)) < 200, "\(what)")
                        #expect(last.t >= to || last.coordinate.distance(to: at(end, 0)) < 200, "\(what)")
                    }
                }
            }
        }
    }

    /// Half a minute around two corners, and only two readings are as fast as a ride. None is as slow as a walk.
    @Test func leavesOutAShortSlowDriveAroundCorners() {
        var walk = PacedWalk()
        walk.go(to: (1000, 0))
        let from = walk.time
        walk.go(to: (1034, 0), (1034, 34), (1068, 34), speed: 3.4)
        let to = walk.time
        walk.go(to: (3000, 34))
        walk.fixes = walk.fixes.filter { ($0.t - from).truncatingRemainder(dividingBy: 5) == 0 }
        for index in walk.fixes.indices where [5, 10].contains(walk.fixes[index].t - from) {
            walk.fixes[index].speed = 4
        }
        for index in walk.fixes.indices where walk.fixes[index].t == from { walk.fixes[index].speed = 3.4 }
        let rides = HikeCut.rides(in: walk.fixes)
        #expect(rides.count == 1)
        #expect(rides.allSatisfy { walk.fixes[$0.lowerBound].t <= from && walk.fixes[$0.upperBound].t >= to })
    }

    /// Half a minute in which each reading is wrong, but the places are those of a walk.
    @Test func aWalkWithOnlyWrongReadingsIsNoDrive() {
        var walk = PacedWalk()
        walk.go(to: (45, 0), speed: 1.5)
        walk.fixes = walk.fixes.filter { $0.t.truncatingRemainder(dividingBy: 5) == 0 }
        walk.fixes.insert(walk.fixes[0], at: 0)
        walk.fixes[0].t = 0
        for (index, speed) in [4, nil, nil, 4, nil, nil, 2.4].enumerated() { walk.fixes[index].speed = speed }
        #expect(walk.fixes.count == 7)
        #expect(HikeCut.rides(in: walk.fixes).isEmpty)
    }

    /// 240 m of road a minute, and only 40 m further. One fix a minute, and every other one without a speed.
    @Test func leavesOutADriveWithAReadingEveryOtherMinute() {
        let fixes = (0...4).map { minute in
            fix(Double(minute) * 60, Double(minute) * 40, 0, speed: minute.isMultiple(of: 2) ? 4 : nil)
        }
        #expect(HikeCut.rides(in: fixes) == [0...4])
    }

    /// Wrong readings a quarter of an hour apart, and none between them.
    @Test func threeWrongReadingsFarApartAreNoDrive() {
        var walk = PacedWalk()
        walk.go(to: (2520, 0))
        for index in walk.fixes.indices {
            walk.fixes[index].speed = [0, 899, 1799].contains(index) ? 4 : nil
        }
        #expect(HikeCut.rides(in: walk.fixes).isEmpty)
    }

    /// Around a lake and back to where it began, so that both ends are the same place.
    @Test func leavesOutASlowDriveInACircle() throws {
        var walk = PacedWalk()
        walk.go(to: (3000, 0))
        walk.go(to: (3000, 3000), (6000, 3000), (6000, 10), (3000, 10), speed: 5)
        walk.go(to: (0, 10))
        let cut = try cut(walk)
        #expect(!cut.line.pieces.joined().contains { at(4500, 1500).distance(to: $0) < 2200 })
        #expect(cut.problem == nil)
    }

    /// What GPS says around a pause is about that moment, not about the pause.
    @Test(arguments: [12.0, 20, 31, 45, 90, 180, 300, 500], [4.0, 5.7, 6, 8])
    func aPauseIsNoDrive(pause: Double, reading: Double) throws {
        for before in [84.0, 3000] {
            for every in Self.every {
                for missing in Self.missing.dropLast() {
                    // Which of the fixes around the pause are wrong. The first after it is 0.
                    for wrong in [[0], [-1], [0, 1], [-1, 0], [-2, -1]] {
                        var walk = PacedWalk()
                        walk.go(to: (before, 0))
                        let from = walk.time
                        walk.vanish(pause)
                        walk.go(to: (6000, 0))
                        walk = thinned(walk, every: every, missing: 0)
                        let next = try #require(walk.fixes.firstIndex { $0.t > from })
                        for index in walk.fixes.indices where missing > 0 && (index - next) % 2 != 0 {
                            walk.fixes[index].speed = nil
                        }
                        // With every other one missing, the next one that was measured.
                        for index in wrong.map({ next + $0 * max(missing, 1) }) where walk.fixes.indices.contains(index)
                        {
                            walk.fixes[index].speed = reading
                        }
                        let what = "\(before) \(every) \(missing) \(wrong)"
                        #expect(HikeCut.rides(in: walk.fixes).isEmpty, "\(what)")
                        if every == 1, before > 1000 { #expect(try cut(walk).line.pieces.count == 1, "\(what)") }
                    }
                }
            }
        }
    }

    /// Hikers made up as for the pace, with hills, rests and GPS that wanders, and somebody who runs all of it: at 6 mph with all
    /// kinds of fixes, and at 7 mph.
    @Test(arguments: 0..<4) func aWalkIsNoDrive(part: Int) {
        for seed in part * 10..<part * 10 + 10 {
            var dice = Dice(seed)
            let hiker = MadeUpHiker(&dice, speed: 1.35)
            let walk = MadeUpWalk(&dice, length: dice.between(4000, 14_000), hills: dice.between(0, 800))
            for running in [nil, 2.7, 3.1] {
                var hiker = hiker
                if let running { (hiker.speed, hiker.daily) = (running, 0) }
                var made = PacedWalk()
                made.fixes = MadeUpHike(hiker, on: walk, &dice, from: 0, every: 1).fixes
                for every in Self.every {
                    for missing in Self.missing {
                        let rides = HikeCut.rides(in: thinned(made, every: every, missing: missing).fixes)
                        #expect(rides.isEmpty, "\(seed) \(running ?? 0) \(every) \(missing) \(rides.count)")
                    }
                }
            }
        }
    }

    @Test func aHikeWithoutATrailIsCutTheSame() throws {
        var driven = PacedWalk()
        driven.go(to: (3000, 0))
        driven.go(to: (3000, 9000), speed: 16)
        driven.go(to: (6000, 9000))
        for walk in [long, driven] {
            let own = try cut(walk, of: .withoutTrail(named: "Hike near Alpena"))
            let other = try cut(walk)
            #expect(own.problem == nil)
            #expect(own.line == other.line && own.circles == other.circles)
            #expect(!String(decoding: own.line.body, as: UTF8.self).contains("Alpena"))
        }
    }

    @Test func leavesOutBothEndsOfADriveNobodySaw() throws {
        // Three minutes in a car during a break.
        var walk = PacedWalk()
        walk.go(to: (3000, 0))
        let from = walk.time
        walk.vanish(180, to: (3000, 4000))
        let until = walk.time
        walk.go(to: (6000, 4000))
        let cut = try cut(walk, pauses: [(from + 0.5, until - 0.5)])
        #expect(nearest(cut, to: 3000, 0) >= 402)
        #expect(nearest(cut, to: 3000, 4000) >= 402)
    }

    /// The first fix is 20 m from the door, and the circle of an earlier hike is off to the other side.
    @Test func aCircleThatIsUsedAgainHidesTheDoorAndNotOnlyTheFix() {
        let walk = [(0...300).map { at(Double($0) * 10, 0) }]
        let cut = HikeCut(
            walk, hiding: [.init(at: at(0, 0))], by: .quarterMile, used: [at(-299, 0)], secret: secret)
        #expect(cut.circles.map(\.middle) == [at(-299, 0)])
        #expect(nearest(cut, to: 20, 0) >= 402.3)
    }

    /// Wherever the circle ended up and however far the fix is out, as far as GPS says it can be.
    @Test func whatIsLeftOutIsMeasuredFromThePlaceItself() {
        var dice = SeededDice(2)
        func around(_ place: (Double, Double), _ most: Double) -> (Double, Double) {
            // Often as far as it can be, as that is where it matters.
            let distance = most * [1, 1, 0.999, .random(in: 0...1, using: &dice)].randomElement(using: &dice)!
            let turn = Double.random(in: 0...(2 * .pi), using: &dice)
            return (place.0 + distance * cos(turn), place.1 + distance * sin(turn))
        }
        for round in 0..<3000 {
            let accuracy = [3.0, 10, 20, 21, 35, 65, 100].randomElement(using: &dice)!
            let fix = around((0, 0), 1000)
            // Twice as far as GPS says is rare, and nobody has a fix right at the door.
            let door = around(fix, 2 * accuracy + 20)
            var used: [Coordinate] = []
            if round.isMultiple(of: 2) {
                let old = around(fix, 300 + max(0, 2 * accuracy - 40))
                used = [at(old.0, old.1)]
            }
            let secret = Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &dice) })
            for reach in HikeCut.Reach.allCases {
                let circle = HikeCut(
                    [], hiding: [.init(at: at(fix.0, fix.1), accuracy: accuracy)], by: reach, used: used, secret: secret
                ).circles[0]
                let nearest = circle.radius - circle.middle.distance(to: at(door.0, door.1))
                #expect(nearest >= reach.distance - 0.5, "\(accuracy) \(used.isEmpty)")
            }
        }
    }

    /// The hiker stopped for a while 70 m further on than where the stop was first noticed.
    @Test func aLongStopIsWhereTheHikerWasMostOfIt() throws {
        var walk = PacedWalk()
        walk.go(to: (4000, 0))
        walk.stay(700)
        walk.go(to: (8000, 0))
        let cut = try cut(walk)
        let circle = try #require(cut.circles.first { $0.middle.distance(to: at(4000, 0)) < 400 })
        #expect(circle.radius - circle.middle.distance(to: at(4000, 0)) >= 402)
        let stops = HikeCut.stops(in: walk.fixes)
        #expect(stops.count == 1 && stops[0].distance(to: at(4000, 0)) < 5, "\(stops)")
    }

    @Test func leavesOutMoreWhenGPSWasGoneAtTheEnd() throws {
        // Into a building, and five minutes later the hike is ended there.
        var walk = long
        walk.vanish(300)
        let gone = try cut(walk, endedAt: walk.time)
        #expect(nearest(gone, to: 6420, 2000) >= 402 + 420)
        // Who stood there already hadn't gone on.
        walk = long
        walk.stay(30)
        walk.vanish(300)
        let stood = try cut(walk, endedAt: walk.time)
        #expect(stood.circles.last?.radius == stood.circles.first?.radius)
    }

    @Test func leavesOutMoreWhenGPSCameLate() throws {
        // Five minutes on foot before the first fix: 420 m.
        let cut = try cut(long, startedAt: -300)
        #expect(nearest(cut, to: -420, 0) >= 402 + 420)
        #expect(cut.circles[0].radius > cut.circles[1].radius)
    }

    @Test func roughFixesAtTheDoorCountAsPlacesButAreNeverSent() throws {
        var walk = PacedWalk(from: (0, 1200))
        walk.go(to: (0, 1100), accuracy: 70)
        walk.vanish(0, to: (0, 700))
        walk.go(to: (0, 0), (4000, 0))
        let start = walk.time
        walk.go(to: (4000, 1500), accuracy: 30)
        #expect(walk.time > start)
        let cut = try cut(walk)
        #expect(nearest(cut, to: 0, 1200) >= 402)
        #expect(!cut.line.pieces.joined().contains { at(4000, 1500).distance(to: $0) < 1400 })
    }

    // MARK: What is left

    @Test func aShortHikeCannotBeSent() throws {
        var walk = PacedWalk()
        walk.go(to: (1200, 0))
        #expect(try cut(walk).problem == .tooShort)
        var far = PacedWalk()
        far.go(to: (2400, 0))
        #expect(try cut(far).problem == nil)
        #expect(try cut(far, .mile).problem == .tooShort)
    }

    @Test func aHikeWithoutGPSCannotBeSent() throws {
        #expect(try cut(PacedWalk()).problem == .tooShort)
    }

    @Test func onlyMichiganCanBeSent() {
        let ohio = [Coordinate(latitude: 40, longitude: -82.5), Coordinate(latitude: 40.05, longitude: -82.5)]
        #expect(HikeCut([ohio], hiding: [], by: .quarterMile, used: [], secret: secret).problem == .notInMichigan)
    }

    @Test func crumbsAreLeftOut() {
        // Along the edge of a circle, in and out of it, and one lone place between two circles.
        let middle = at(0, 0)
        var edge: [Coordinate] = []
        for step in 0..<400 {
            let turn = Double(step) / 400 * 2 * .pi
            let distance = HikeCut.Reach.quarterMile.distance + HikeCut.margin + 12 * sin(Double(step))
            edge.append(at(distance * cos(turn), distance * sin(turn)))
        }
        let cut = HikeCut([edge], hiding: [.init(at: middle)], by: .quarterMile, used: [middle], secret: secret)
        #expect(cut.line.pieces.isEmpty)
        let two = HikeCut(
            [[at(0, 0), at(765, 0), at(1530, 0)]], hiding: [.init(at: at(0, 0)), .init(at: at(1530, 0))],
            by: .quarterMile, used: [at(0, 0), at(1530, 0)], secret: secret)
        #expect(two.line.pieces.isEmpty)
        #expect(!two.staysHere.isEmpty)
    }

    // MARK: What the line tells

    @Test func theBodyHasOnlyPlaces() throws {
        let body = String(decoding: try cut(long).line.body, as: UTF8.self)
        let place = #"\[-?\d+\.\d{5},-?\d+\.\d{5}\]"#
        let piece = #"\[\#(place)(,\#(place))+\]"#
        #expect(
            body.range(of: #"^\{"format":1,"pieces":\[\#(piece)(,\#(piece))*\]\}$"#, options: .regularExpression) != nil
        )
        #expect(!body.contains("187"))
    }

    /// The service has the same file in its tests.
    @Test func theBodyIsAsTheServiceExpectsIt() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(
            path: "../../../../../share/test/example.json")
        let line = HikeLine([
            [
                Coordinate(latitude: 44.51234, longitude: -84.7), Coordinate(latitude: 44.515, longitude: -84.70081),
                Coordinate(latitude: 44.51702, longitude: -84.70219),
            ],
            [
                Coordinate(latitude: 44.52500, longitude: -84.71004),
                Coordinate(latitude: 44.52311, longitude: -84.70777),
            ],
        ])
        #expect(try Data(contentsOf: file) == line.body)
    }

    @Test func writesFiveDecimals() {
        #expect(HikeLine.text(-83.000004) == "-83.00000")
        #expect(HikeLine.text(-0.00001) == "-0.00001")
        #expect(HikeLine.text(44.1) == "44.10000")
        #expect(HikeLine.text(44.999996) == "45.00000")
    }

    @Test func saysNothingOfTheDirectionOrTheOrder() throws {
        var there = PacedWalk()
        there.go(to: (3000, 0), (3000, 200), (-3000, 200), (-3000, 3000))
        // The same way from the other end.
        var back = there
        back.fixes = zip(there.fixes, there.fixes.reversed()).map { now, then in
            var fix = then
            fix.t = now.t
            return fix
        }
        let used = [at(40, 30), at(-3020, 2900)]
        let (a, b) = (try cut(there, used: used), try cut(back, used: used))
        #expect(a.line.pieces.count == b.line.pieces.count)
        for (one, other) in zip(a.line.pieces, b.line.pieces) {
            // The first few steps differ, as fixes begin at one of the ends.
            #expect(one[0].distance(to: other[0]) < 15)
            #expect(one[one.count - 1].distance(to: other[other.count - 1]) < 15)
        }
    }

    @Test func saysNothingOfTheSpeed() throws {
        func bend(_ speed: Double) throws -> [Double] {
            var walk = PacedWalk()
            // A wide curve, so that there is a place every few steps.
            for step in 1...120 {
                let turn = Double(step) / 120 * .pi
                walk.go(to: (2500 - 2500 * cos(turn), 2500 * sin(turn)), speed: speed)
            }
            let line = try cut(walk, used: [at(0, 0), at(5000, 0)]).line
            return line.pieces.flatMap { zip($0, $0.dropFirst()).map { $0.distance(to: $1) } }
        }
        let (slow, fast) = (try bend(0.8), try bend(2.8))
        let means = [slow, fast].map { $0.reduce(0, +) / Double($0.count) }
        #expect(abs(means[0] - means[1]) < 0.12 * means[0], "\(means)")
        // Every place is a whole number of steps of 5 m from the one before, whatever the speed.
        for spacing in [slow, fast] {
            let off = spacing.dropLast().filter { abs($0 / 5 - ($0 / 5).rounded()) > 0.35 }.count
            #expect(Double(off) < 0.1 * Double(spacing.count), "\(off) of \(spacing.count)")
        }
    }

    @Test func theLineIsStillRight() throws {
        var walk = PacedWalk()
        for step in 1...300 { walk.go(to: (Double(step) * 20, 60 * sin(Double(step) / 8))) }
        let cut = try cut(walk)
        let whole = walk.fixes.map(\.coordinate)
        for place in cut.line.pieces.joined() { #expect(place.distance(to: whole) < 4) }
    }

    @Test func aLineThatIsTooLongGetsCoarser() {
        var dice = SeededDice(1)
        let walk = (0..<30_000).map { at(Double($0) * 5, Double.random(in: 0...40, using: &dice)) }
        let cut = HikeCut([walk], hiding: [], by: .quarterMile, used: [], secret: secret)
        #expect(cut.line.pieces.joined().count <= HikeLine.mostPoints)
        #expect(cut.line.length > 125_000)
    }

    // MARK: Attacks on the circles

    /// The hikes of one person, who sends all of them. Each begins at the same door, as well as GPS finds it.
    private func home(
        _ seed: UInt64, hikes: Int, blur: Double = 12, withLines: Bool = true
    ) -> (home: Coordinate, circles: [Coordinate], cuts: [HikeCut]) {
        var dice = SeededDice(seed)
        let secret = Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &dice) })
        let door = (Double.random(in: -2000...2000, using: &dice), Double.random(in: -2000...2000, using: &dice))
        var (used, cuts) = ([Coordinate](), [HikeCut]())
        for _ in 0..<hikes {
            func near() -> Double { (0..<4).reduce(0) { sum, _ in sum + .random(in: -blur...blur, using: &dice) } / 2 }
            let start = at(door.0 + near(), door.1 + near())
            let end = at(door.0 + near(), door.1 + near())
            let turn = Double.random(in: 0...(2 * .pi), using: &dice)
            let out = (1...100).map { at(door.0 + Double($0) * 30 * cos(turn), door.1 + Double($0) * 30 * sin(turn)) }
            let back = (1...100).reversed().map {
                at(door.0 + Double($0) * 30 * cos(turn + 0.6), door.1 + Double($0) * 30 * sin(turn + 0.6))
            }
            let cut = HikeCut(
                withLines ? [[start] + out + back + [end]] : [], hiding: [.init(at: start), .init(at: end)],
                by: HikeCut.Reach.allCases.randomElement(using: &dice)!, used: used, secret: secret)
            used += cut.circles.map(\.middle)
            cuts.append(cut)
        }
        return (at(door.0, door.1), used, cuts)
    }

    /// Someone who has all of these hikes and can even see the middle of each circle.
    @Test func manyHikesFromOneHomeTellNoMoreThanOne() {
        var distances: [Double] = []
        var homesWithMore = 0
        for seed in 1...300 {
            let (home, circles, _) = home(UInt64(seed), hikes: 25, withLines: false)
            let different = Set(circles)
            if different.count > 1 { homesWithMore += 1 }
            distances.append(home.distance(to: circles[0]))
        }
        // Never two circles that could be laid over each other.
        #expect(homesWithMore <= 6, "\(homesWithMore)")
        // The home is spread over all of the circle around the middle: a quarter of them within half of it.
        #expect(distances.max()! < HikeCut.farthest + 30)
        let near = distances.filter { $0 < HikeCut.farthest / 2 }.count
        #expect((50...105).contains(near), "\(near)")
    }

    /// Who only has the lines looks for the middle of a circle that all of them end at.
    @Test func theMiddleOfTheCutsIsNotTheHome() {
        var misses: [Double] = []
        for seed in 1...40 {
            let (home, _, cuts) = home(UInt64(1000 + seed), hikes: 12)
            let ends = cuts.flatMap { cut in cut.line.pieces.flatMap { [($0[0], cut), ($0[$0.count - 1], cut)] } }
            func badness(_ place: Coordinate) -> Double {
                ends.reduce(0) { $0 + abs(place.distance(to: $1.0) - $1.1.circles[0].radius) }
            }
            var best = home
            var step = 400.0
            while step > 2 {
                let around = (0..<8).map { corner in
                    let to = Geo.destination(
                        lat: best.latitude, lon: best.longitude, bearing: Double(corner) * 45, distance: step)
                    return Coordinate(latitude: to.lat, longitude: to.lon)
                }
                if let better = around.min(by: { badness($0) < badness($1) }), badness(better) < badness(best) {
                    best = better
                } else {
                    step /= 2
                }
            }
            misses.append(best.distance(to: home))
        }
        misses.sort()
        #expect(misses[misses.count / 2] > 120, "\(misses)")
        #expect(misses[4] > 40, "\(misses)")
    }

    /// Everybody knows where a parking lot is, and so how far off its circle is. That may not tell anything about a home nearby.
    @Test func aKnownPlaceDoesNotGiveAwayAnother() {
        var misses: [Double] = []
        for seed in 0..<200 {
            let secret = Data(SHA256.hash(data: Data([UInt8(seed)])))
            func middle(_ place: Coordinate) -> Coordinate {
                HikeCut([], hiding: [.init(at: place)], by: .quarterMile, used: [], secret: secret).circles[0].middle
            }
            let (lot, home) = (at(0, 0), at(900, 300))
            let (a, b) = (middle(lot), middle(home))
            let guess = Coordinate(
                latitude: b.latitude - (a.latitude - lot.latitude),
                longitude: b.longitude - (a.longitude - lot.longitude))
            misses.append(guess.distance(to: home))
        }
        misses.sort()
        #expect(misses[100] > 180, "\(misses[100])")
        #expect(misses[10] > 40, "\(misses[10])")
    }

    @Test func theSizeOfTheCircleDoesNotTellHowFarOffItIs() {
        for reach in HikeCut.Reach.allCases {
            let radii = (0..<50).map { number in
                HikeCut([], hiding: [.init(at: at(Double(number) * 77, 0))], by: reach, used: [], secret: secret)
                    .circles[0].radius
            }
            #expect(Set(radii) == [reach.distance + HikeCut.margin])
        }
    }

    /// Two sizes with two different middles would give the place away.
    @Test func leavingOutMoreKeepsTheMiddle() throws {
        let middles = try HikeCut.Reach.allCases.map { try cut(long, $0).circles.map(\.middle) }
        #expect(Set(middles).count == 1)
        #expect(try cut(long, secret: Data(repeating: 8, count: 32)).circles.map(\.middle) != middles[0])
    }

    /// Wherever the first circle ended up, the next hikes find it again, and the chosen distance is kept all the same.
    @Test func aCircleThatIsUsedAgainStillHidesThePlace() {
        for seed in 1...100 {
            let (home, _, cuts) = home(UInt64(5000 + seed), hikes: 6, blur: 25)
            for cut in cuts {
                let reach = cut.circles[0].radius - HikeCut.margin
                for piece in cut.line.pieces {
                    // GPS says that it starts up to 70 m from the door, and 60 m are allowed for.
                    #expect(home.distance(to: piece) > reach - 12)
                }
            }
        }
    }
}
