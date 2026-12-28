import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// Walks along lines with a fix every second, and tells how far it still was at each.
private struct Walker {
    var tracker: HikeTracker
    var time = 0.0
    var last: Coordinate?
    /// How far it still was after each fix, m. Nil when nothing was said.
    var left: [Double?] = []
    var events: [HikeTracker.Event] = []
    var fixes: [GPSFix] = []

    init(_ course: [Coordinate], kind: RouteCourse.Kind, trails: [[Coordinate]]? = nil, walk: Hike.Walk? = nil) {
        tracker = HikeTracker(
            graph: TrailGraph(lines: trails ?? [course]), startedAt: 0,
            course: RouteCourse(course, kind: kind, walk: walk))
    }

    var place: HikeTracker.Place? { if case .on(let place) = tracker.onRoute { place } else { nil } }
    var isOff: Bool { if case .off = tracker.onRoute { true } else { false } }

    mutating func fix(at place: Coordinate, speed: Double?, accuracy: Double = 5) {
        let fix = GPSFix(
            t: time, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: accuracy, speed: speed)
        events += tracker.ingest(fix)
        fixes.append(fix)
        left.append(self.place?.left)
        last = place
        time += 1
    }

    /// - Parameter wander: How far each fix is out, m, to one side and then the other.
    mutating func walk(_ line: [Coordinate], speed: Double = 1.4, wander: Double = 0, accuracy: Double = 5) {
        let edge = TrailGraph.Edge(line)
        for (i, offset) in stride(from: 0, through: edge.length, by: speed).enumerated() {
            let here = edge.point(at: offset)
            let out = wander * sin(Double(i) * 0.7) / 111_195
            fix(
                at: Coordinate(latitude: here.latitude + out, longitude: here.longitude + out), speed: speed,
                accuracy: accuracy)
        }
    }

    mutating func stand(_ seconds: Int) {
        for i in 0..<seconds {
            guard let last else { return }
            let out = 3 * sin(Double(i)) / 111_195
            let here = last
            fix(at: Coordinate(latitude: here.latitude + out, longitude: here.longitude), speed: 0)
            self.last = here
        }
    }
}

private func part(_ line: [Coordinate], _ from: Double, _ to: Double) -> [Coordinate] {
    TrailGraph.Edge(line).part(from: from, to: to)
}

private let straight = [at(0, 0), at(2000, 0)]
private let thereAndBack = straight + [at(0, 0)]
/// 2,000 m round.
private let round = [at(0, 0), at(500, 0), at(500, 500), at(0, 500), at(0, 0)]

private func near(_ value: Double?, _ wanted: Double, within limit: Double = 25) -> Bool {
    value.map { abs($0 - wanted) <= limit } ?? false
}

struct RouteProgressTests {
    @Test func countsDownFromTheStartToTheEnd() {
        var walker = Walker(straight, kind: .oneWay)
        walker.walk(straight, wander: 6)
        let left = walker.left.compactMap(\.self)
        #expect(left.count == walker.left.count)
        #expect(near(left.first, 2000) && zip(left, left.dropFirst()).allSatisfy { $1 <= $0 + 8 && $1 >= $0 - 40 })
        #expect(walker.place?.isFinished == true && walker.place?.left == 0)
        #expect(walker.events.filter { $0 == .endOfRoute }.count == 1)
    }

    /// Both ways run over the same ground, so the nearest place says nothing.
    @Test func thereAndBackNeverJumps() {
        var walker = Walker(thereAndBack, kind: .thereAndBack)
        walker.walk(thereAndBack, wander: 6)
        let left = walker.left.compactMap(\.self)
        #expect(near(left.first, 4000) && near(left[left.count / 4], 3000, within: 40))
        #expect(near(left[left.count * 3 / 4], 1000, within: 40))
        #expect(zip(left, left.dropFirst()).allSatisfy { abs($1 - $0) <= 45 })
        #expect(walker.place?.isFinished == true)
    }

    @Test func turningRoundEarlyGoesHomeFromThere() {
        var walker = Walker(thereAndBack, kind: .thereAndBack)
        walker.walk(part(straight, 0, 700))
        #expect(near(walker.place?.left, 3300))
        // A few steps back for something dropped are not the way home.
        walker.walk(part(straight, 700, 660))
        #expect(near(walker.place?.left, 3300, within: 60))
        walker.walk(part(straight, 660, 300))
        #expect(near(walker.place?.left, 300))
        walker.walk(part(straight, 300, 0))
        #expect(walker.place?.isFinished == true)
    }

    @Test(arguments: [false, true]) func aLoopCanBeWalkedEitherWay(isBackwards: Bool) {
        var walker = Walker(round, kind: .loop)
        let way = isBackwards ? round.reversed() : round
        walker.walk(part(way, 0, 30))
        #expect(near(walker.place?.left, 2000, within: 45))
        walker.walk(part(way, 30, 800))
        #expect(near(walker.place?.left, 1200))
        walker.walk(part(way, 800, 2000))
        #expect(walker.place?.isFinished == true)
        let left = walker.left.compactMap(\.self)
        #expect(zip(left, left.dropFirst()).allSatisfy { abs($1 - $0) <= 80 })
    }

    /// Parked half way round, the loop ends there again.
    @Test(arguments: [false, true]) func aLoopBegunInTheMiddleEndsThere(isBackwards: Bool) {
        var walker = Walker(round, kind: .loop)
        let way = part(round, 900, 2000) + part(round, 0, 900).dropFirst()
        walker.walk(isBackwards ? way.reversed() : way)
        let left = walker.left.compactMap(\.self)
        #expect(near(left.first, 2000) && near(left[left.count / 2], 1000, within: 40))
        #expect(walker.place?.isFinished == true)
        #expect(walker.left[100...(left.count - 60)].allSatisfy { ($0 ?? 0) > 20 })
    }

    /// The car can be a little way along the loop. All of the loop is still to come, whichever way the hiker goes.
    @Test(arguments: [false, true]) func aLoopJoinedNearItsStartEndsWhereItWasJoined(isBackwards: Bool) {
        var walker = Walker(round, kind: .loop)
        let way = part(round, 200, 2000) + part(round, 0, 200).dropFirst()
        walker.walk(part(isBackwards ? way.reversed() : way, 0, 1000))
        #expect(near(walker.left[5], 2000) && near(walker.place?.left, 1000))
        walker.walk(part(isBackwards ? way.reversed() : way, 1000, 1900))
        #expect(near(walker.place?.left, 100) && walker.place?.isFinished == false)
        #expect(!walker.events.contains(.backAtStart) && !walker.events.contains(.endOfRoute))
        walker.walk(part(isBackwards ? way.reversed() : way, 1900, 2000))
        #expect(walker.place?.isFinished == true && walker.events.contains(.backAtStart))
    }

    /// The car is where the loop was joined, so that is where it ends. Going back to its marked start first and turning
    /// round there changes nothing about that.
    @Test(arguments: [30.0, 40, 60, 75, 80, 120, 200, 350], [5.0, 20, 35])
    func aLoopEndsWhereItWasJoined(joined: Double, accuracy: Double) {
        for line in [round, round.reversed()] {
            var walker = Walker(line, kind: .loop)
            walker.walk(part(line, joined, 0) + part(line, 0, 500).dropFirst(), accuracy: accuracy)
            #expect(
                near(walker.place?.left, 1500 + joined, within: 20 + 2 * accuracy) && walker.place?.isFinished == false)
            // Only someone who has been away from the car is back there.
            #expect(walker.events.filter { $0 == .backAtStart }.count <= (joined > 60 ? 1 : 0))
            walker.events = []
            walker.walk(part(line, 500, 2000) + part(line, 0, joined - 26).dropFirst(), accuracy: accuracy)
            walker.walk(part(line, joined - 26, joined), accuracy: accuracy)
            for _ in 0..<15 { walker.fix(at: part(line, 0, joined).last!, speed: 0, accuracy: accuracy) }
            #expect(walker.place?.isFinished == true && walker.events.filter { $0 == .backAtStart }.count == 1)
            // Over the start and on the other way it is the same.
            var other = Walker(line, kind: .loop)
            other.walk(part(line, joined, 0) + part(line, 2000, joined + 100).dropFirst(), accuracy: accuracy)
            #expect(near(other.place?.left, 100, within: 20 + 2 * accuracy) && other.place?.isFinished == false)
            #expect(!other.events.contains(.backAtStart))
        }
    }

    /// Joined on the stem, the part before that isn't walked.
    @Test func aStemJoinedOnTheWayEndsThere() {
        let stem = [at(-400, 0), at(0, 0)]
        let line = stem + round.dropFirst() + [at(-400, 0)]
        for loop in [round, round.reversed()] {
            var walker = Walker(line, kind: .loop, trails: [stem, round])
            walker.walk([at(-250, 0)] + loop)
            #expect(near(walker.left[5], 2500) && near(walker.place?.left, 250))
            #expect(abs((walker.place?.total ?? 0) - 2500) < 5)
            walker.walk([at(0, 0), at(-250, 0)])
            #expect(walker.place?.isFinished == true && walker.events.contains(.backAtStart))
        }
    }

    /// The same for there and back, also when the hiker goes to the start first.
    @Test(arguments: [false, true]) func thereAndBackJoinedNearItsStartEndsThere(isStartFirst: Bool) {
        var walker = Walker(thereAndBack, kind: .thereAndBack)
        if isStartFirst {
            walker.walk(part(straight, 300, 0))
            #expect(near(walker.place?.left, 3700, within: 60) && walker.place?.isFinished == false)
            walker.walk(part(straight, 0, 300))
        }
        walker.walk(part(straight, 300, 2000))
        #expect(near(walker.place?.left, 1700) && !walker.events.contains(.backAtStart))
        walker.walk(part(straight, 2000, 400))
        #expect(near(walker.place?.left, 100) && walker.place?.isFinished == false)
        walker.walk(part(straight, 400, 300))
        #expect(walker.place?.isFinished == true && walker.events.contains(.backAtStart))
    }

    /// The way back runs beside the way out, and the end is close to where the hiker stands.
    @Test func oneBadFixAtTheEndIsNotTheEnd() {
        let line = [at(0, 0), at(515, 0), at(515, 40), at(0, 40)]
        var walker = Walker(line, kind: .oneWay)
        walker.walk(part(line, 0, 80))
        walker.stand(20)
        for bad in [at(80, 40), at(40, 40), at(10, 40), at(0, 40)] {
            walker.fix(at: bad, speed: 0)
            #expect(walker.place?.isFinished != true)
            walker.fix(at: at(80, 0), speed: 0)
            walker.stand(20)
            #expect(near(walker.place?.left, 990, within: 40))
        }
        #expect(!walker.events.contains(.endOfRoute))
        walker.walk(part(line, 80, 1070))
        #expect(walker.place?.isFinished == true && walker.events.filter { $0 == .endOfRoute }.count == 1)
    }

    /// The same, and after it GPS is too rough to tell the two apart by a move.
    @Test(arguments: [1, 2]) func badFixesAtTheEndAreNotTheEnd(count: Int) {
        let line = [at(0, 0), at(400, 0), at(400, 38), at(0, 38)]
        var walker = Walker(line, kind: .oneWay)
        walker.walk(part(line, 0, 66))
        for _ in 0..<count { walker.fix(at: at(0, 38), speed: 0) }
        for _ in 0..<30 { walker.fix(at: at(66, 0), speed: 0, accuracy: 30) }
        #expect(walker.place?.isFinished == false && !walker.events.contains(.endOfRoute))
        if count == 1 { #expect(walker.left.suffix(31).allSatisfy { near($0, 772, within: 30) }) }
        walker.walk(part(line, 66, 838))
        #expect(walker.place?.isFinished == true && walker.events.filter { $0 == .endOfRoute }.count == 1)
    }

    /// GPS often begins with a bad fix, and one can come soon after. The hike neither begins nor ends there.
    @Test(arguments: [0, 1, 4, 9, 15, 25, 40], [50.0, 70]) func aBadFixNearTheStartIsNotLeavingIt(
        second: Int, out: Double
    ) {
        let ring = (0...16).map { i in
            let turn = 2 * .pi * Double(i) / 16
            return at(150 - 150 * cos(turn), 150 * sin(turn))
        }
        let other = (0...16).map { i in
            let turn = 2 * .pi * Double(i) / 16
            return at(100 * cos(turn) - 100, 100 * sin(turn))
        }
        let bend = [at(0, 0), at(400, 0), at(400, 300)]
        let courses: [([Coordinate], RouteCourse.Kind)] = [
            (ring, .loop), (ring + other.dropFirst(), .loop), (bend + bend.reversed().dropFirst(), .thereAndBack),
        ]
        for (line, kind) in courses {
            let edge = TrailGraph.Edge(line)
            for bad in [edge.point(at: out), edge.point(at: edge.length - out), at(0, out), at(0, -out)] {
                // Rough enough that the bad fix could be a good one.
                let accuracy = 22.0
                var walker = Walker(line, kind: kind)
                func walk(to end: Double) {
                    while Double(walker.fixes.count) * 1.4 < end {
                        let isBad = walker.fixes.count == second
                        let here = edge.point(at: Double(walker.fixes.count) * 1.4)
                        walker.fix(at: isBad ? bad : here, speed: 1.4, accuracy: accuracy)
                    }
                }
                walk(to: edge.length - 100)
                #expect(!walker.events.contains(.backAtStart) && !walker.events.contains(.endOfRoute))
                #expect(walker.events.filter { $0 == .reachedTrail }.count == 1)
                #expect(near(walker.left.last ?? nil, 100, within: 45) && walker.place?.isFinished == false)
                #expect(abs((walker.place?.total ?? 0) - edge.length) < 45)
                walk(to: edge.length)
                for _ in 0..<15 { walker.fix(at: line[0], speed: 0, accuracy: accuracy) }
                #expect(walker.place?.isFinished == true && walker.tracker.isBackAtStart)
                #expect(walker.events.filter { $0 == .backAtStart }.count == 1)
            }
        }
    }

    /// Nearly back and on the way out again are the same place.
    @Test(arguments: [12.0, 22, 30]) func nearlyBackIsNotOnTheWayOutAgain(accuracy: Double) {
        for more in stride(from: 0.0, to: 50, by: 1) {
            let out = [at(0, 0), at(400, 0), at(400, 300 + more)]
            let line = out + out.reversed().dropFirst()
            let edge = TrailGraph.Edge(line)
            var walker = Walker(line, kind: .thereAndBack)
            for offset in stride(from: 0, through: edge.length, by: 1.4) {
                walker.fix(at: edge.point(at: offset), speed: 1.4, accuracy: accuracy)
            }
            for _ in 0..<15 { walker.fix(at: line[0], speed: 0, accuracy: accuracy) }
            #expect(walker.left.suffix(150).allSatisfy { $0 ?? .infinity < 250 })
            #expect(walker.place?.isFinished == true && walker.events.filter { $0 == .backAtStart }.count == 1)
        }
    }

    /// The last steps are shorter than GPS wanders, so they are no move of their own.
    @Test(arguments: [10.0, 20, 26, 30, 35]) func stoppingAtTheEndWithRoughGPSIsTheEnd(rest: Double) {
        let accuracy = 24.0
        // A move is counted each 27 fixes.
        let length = 27 * 1.4 * 14 + rest
        let line = [at(0, 0), at(length, 0)]
        let half = [at(0, 0), at(length / 2, 0)]
        for (line, kind) in [(line, RouteCourse.Kind.oneWay), (half + [at(0, 0)], .thereAndBack)] {
            var walker = Walker(line, kind: kind)
            let edge = TrailGraph.Edge(line)
            for offset in stride(from: 0, through: length, by: 1.4) {
                walker.fix(at: edge.point(at: offset), speed: 1.4, accuracy: accuracy)
            }
            for _ in 0..<15 { walker.fix(at: edge.point(at: length), speed: 0, accuracy: accuracy) }
            #expect(walker.place?.isFinished == true)
            #expect(walker.events.contains(kind == .oneWay ? .endOfRoute : .backAtStart))
        }
    }

    /// One rough fix close to the end, while the hiker stands on the other side of a narrow bend.
    @Test func aStopOppositeTheEndIsNotTheEnd() {
        let line = [at(0, 0), at(110, 0), at(110, 2), at(50, 2)]
        var walker = Walker(line, kind: .oneWay)
        walker.walk(part(line, 0, 90))
        walker.fix(at: at(50, 2), speed: 0, accuracy: 40)
        for _ in 0..<20 { walker.fix(at: at(90, 0), speed: 0, accuracy: 40) }
        #expect(walker.place?.isFinished == false && !walker.events.contains(.endOfRoute))
    }

    /// One fix that is out by as much as it says, or a few with none between them.
    @Test func theEndTakesSomeTimeThere() {
        let line = [at(0, 0), at(200, 0)]
        var walker = Walker(line, kind: .oneWay)
        walker.walk(part(line, 0, 160), speed: 1)
        walker.walk(part(line, 161, 170), speed: 1, accuracy: 15)
        for _ in 0..<10 { walker.fix(at: at(170, 0), speed: 0, accuracy: 15) }
        walker.fix(at: at(185, 0), speed: 0, accuracy: 15)
        for _ in 0..<30 { walker.fix(at: at(170, 0), speed: 0, accuracy: 15) }
        #expect(walker.place?.isFinished == false && !walker.events.contains(.endOfRoute))
        var other = Walker(line, kind: .oneWay)
        other.walk(part(line, 0, 160))
        for _ in 0..<2 {
            other.fix(at: at(185, 0), speed: 0, accuracy: 20)
            other.time += 11
        }
        #expect(other.place?.isFinished == false)
        other.fix(at: at(185, 0), speed: 0, accuracy: 20)
        #expect(other.place?.isFinished == true)
    }

    /// A few steps from the start and back, with one rough fix and one wild one on the way: nobody has walked the loop.
    @Test(arguments: [1.0, 11, 25]) func aRoughAndAWildFixAreNotLeavingTheStart(gap: Double) {
        let square = [at(0, 0), at(100, 0), at(100, 100), at(0, 100), at(0, 0)]
        for back in [[37.0], [40, 38, 36, 35, 35, 35, 35, 35, 35, 35, 35, 35]] {
            var walker = Walker(square, kind: .loop)
            for _ in 0..<22 { walker.fix(at: at(0, 0), speed: 0) }
            for x in stride(from: 5.0, through: 35, by: 5) { walker.fix(at: at(x, 0), speed: 5) }
            walker.fix(at: at(66, 0), speed: 0, accuracy: 20)
            walker.time += gap - 1
            for (out, accuracy) in [(100.0, 20.0)] + back.map({ ($0, 23) }) {
                walker.fix(at: at(out, 0), speed: 0, accuracy: accuracy)
            }
            for x in stride(from: 25.0, through: 0, by: -5) { walker.fix(at: at(x, 0), speed: 5) }
            walker.stand(30)
            #expect(walker.place?.isFinished == false)
            #expect(!walker.events.contains(.endOfRoute) && !walker.events.contains(.backAtStart))
        }
    }

    /// The end is close by straight across, but the hiker is still on the part before the bend.
    @Test func aStopBeforeTheLastBendIsNotTheEnd() {
        let line = [at(0, 0), at(300, 0), at(300, 20), at(280, 20)]
        var walker = Walker(line, kind: .oneWay)
        walker.walk(part(line, 0, 293), speed: 1)
        for _ in 0..<21 { walker.fix(at: at(294, 0), speed: 0, accuracy: 20) }
        #expect(walker.place?.isFinished == false && !walker.events.contains(.endOfRoute))
        walker.walk(part(line, 294, 340), speed: 1)
        walker.stand(12)
        #expect(walker.place?.isFinished == true)
    }

    /// Also when that is only a few steps from its marked start.
    @Test func aLoopJoinedCloseToItsStartEndsWhereItWasJoined() {
        let square = [at(0, 0), at(100, 0), at(100, 100), at(0, 100), at(0, 0)]
        for line in [square, square.reversed()] {
            let way = part(line, 20, 400) + part(line, 0, 20).dropFirst()
            var walker = Walker(line, kind: .loop)
            walker.walk(part(way, 0, 360), speed: 2)
            walker.stand(30)
            #expect(walker.place?.isFinished == false && !walker.events.contains(.endOfRoute))
            walker.walk(part(way, 360, 400), speed: 2)
            walker.stand(12)
            #expect(walker.place?.isFinished == true)
        }
    }

    /// The same on its last side, where the marked start is nearly as close.
    @Test(arguments: [3.0, 8, 15, 20]) func aLoopJoinedJustBeforeItsStartEndsWhereItWasJoined(before: Double) {
        let square = [at(0, 0), at(100, 0), at(100, 100), at(0, 100), at(0, 0)]
        for line in [square, square.reversed()] {
            // Over the start at once, or round to it at last.
            for way in [
                part(line, 400 - before, 400) + part(line, 0, 400 - before).dropFirst(),
                part(line, 400 - before, 0) + part(line, 400, 400 - before).dropFirst(),
            ] {
                var walker = Walker(line, kind: .loop)
                walker.walk(part(way, 0, 363), speed: 1)
                walker.stand(30)
                #expect(walker.place?.isFinished == false && !walker.events.contains(.endOfRoute))
                walker.walk(part(way, 363, 400), speed: 1)
                walker.stand(12)
                #expect(walker.place?.isFinished == true)
            }
        }
    }

    /// The two sides are close together, and the first fix is nearer to the wrong one.
    @Test(arguments: [20.0, 40, 75]) func aNarrowLoopEndsWhereItWasJoined(joined: Double) {
        let line = [at(0, 0), at(150, 0), at(150, 16), at(0, 16), at(0, 0)]
        for line in [line, line.reversed()] {
            for way in [1.0, -1] {
                let edge = TrailGraph.Edge(line)
                // On the first side, and just opposite.
                let start = line[1] == at(150, 0) ? joined : 332 - joined
                func place(_ walked: Double) -> Coordinate {
                    edge.point(at: (start + way * walked + 332).truncatingRemainder(dividingBy: 332))
                }
                var walker = Walker(line, kind: .loop)
                walker.fix(at: at(joined, 9), speed: 1, accuracy: 10)
                for walked in 1...331 {
                    walker.fix(at: place(Double(walked)), speed: 1)
                    let here = place(Double(walked))
                    guard here.distance(to: at(joined, 16)) < 0.6 else { continue }
                    for _ in 0..<15 { walker.fix(at: here, speed: 0) }
                    #expect(walker.place?.isFinished == false && !walker.events.contains(.endOfRoute))
                }
                for _ in 0..<15 { walker.fix(at: at(joined, 0), speed: 0) }
                #expect(walker.place?.isFinished == true && walker.events.contains(.backAtStart))
            }
        }
    }

    /// However close its two sides are, whichever way it is drawn and walked, and with a first fix between the two. When
    /// those are as close as two drawings of one trail, that fix has to be nearer to the right one.
    @Test(arguments: [6.0, 10, 16], [8.0, 40, 75, 142]) func aSlimLoopIsFinished(width: Double, joined: Double) {
        let box = [at(0, 0), at(150, 0), at(150, width), at(0, width), at(0, 0)]
        for (line, start) in [(box, joined), (box.reversed(), 300 + 2 * width - joined)] {
            let edge = TrailGraph.Edge(line)
            for (way, speed, out) in [
                (1.0, 1.4, 0.0), (1, 2, 0.5), (1, 4.5, 0.5), (-1, 1.4, 0), (-1, 2, 0.5), (-1, 4.5, 0.5),
            ] {
                var walker = Walker(line, kind: .loop)
                walker.fix(at: at(joined, width > 10 ? out * width : out * 6), speed: speed, accuracy: 10)
                for walked in stride(from: speed, to: edge.length, by: speed) {
                    let place = (start + way * walked + edge.length).truncatingRemainder(dividingBy: edge.length)
                    walker.fix(at: edge.point(at: place), speed: speed)
                }
                for _ in 0..<20 { walker.fix(at: at(joined, 0), speed: 0) }
                #expect(walker.place?.isFinished == true, "\(way) \(speed) \(out)")
                #expect(walker.events.contains(.backAtStart) || walker.events.contains(.endOfRoute))
            }
        }
    }

    /// A rest on the other side of the loop, 32 m across from where it was joined, after a first fix that is 10 m out.
    @Test func aRestOppositeTheJoinIsNotTheEnd() {
        let line = [at(0, 0), at(150, 0), at(150, 32), at(0, 32), at(0, 0)]
        let edge = TrailGraph.Edge(line)
        func place(_ walked: Double) -> Coordinate {
            edge.point(at: (8 + walked).truncatingRemainder(dividingBy: edge.length))
        }
        var walker = Walker(line, kind: .loop)
        walker.fix(at: at(8, 10), speed: 1, accuracy: 10)
        for walked in 1...316 { walker.fix(at: place(Double(walked)), speed: 1) }
        for _ in 0..<15 { walker.fix(at: place(316), speed: 0) }
        #expect(walker.place?.isFinished == false && !walker.events.contains(.backAtStart))
        for walked in 317...364 { walker.fix(at: place(Double(walked)), speed: 1) }
        for _ in 0..<15 { walker.fix(at: place(364), speed: 0) }
        #expect(walker.place?.isFinished == true && walker.events.contains(.backAtStart))
    }

    /// A wild fix beside the route says nothing about how far the hiker is along it.
    @Test func aWildFixBesideTheRouteDoesNotHideTheWalk() {
        let square = [at(0, 0), at(65, 0), at(65, 65), at(0, 65), at(0, 0)]
        let edge = TrailGraph.Edge(square)
        var walker = Walker(square, kind: .loop)
        for offset in [0.0, 5, 10, 22, 34, 46, 57, 62, 67, 80, 127, 205, 235, 245, 250, 255, 260] {
            walker.time = offset / 5
            walker.fix(at: offset == 80 ? at(45, -31) : edge.point(at: offset), speed: 5)
        }
        for _ in 0..<20 { walker.fix(at: at(0, 0), speed: 0) }
        #expect(walker.place?.isFinished == true)
    }

    /// Three fixes are enough to tell that the hiker has been away, also with long gaps between them.
    @Test(arguments: [
        [0, 5, 10, 65, 70, 125, 200, 255, 260],
        [0, 5, 10, 22, 34, 46, 57, 62, 66, 114, 205, 235, 245, 250, 255, 260],
        // The last of the three is on the second half.
        [0, 5, 10, 22, 34, 46, 57, 62, 66, 135, 205, 235, 245, 250, 255, 260],
    ]) func aLoopWithFewFixesIsFinished(offsets: [Double]) {
        let square = [at(0, 0), at(65, 0), at(65, 65), at(0, 65), at(0, 0)]
        for line in [square, square.reversed()] {
            var walker = Walker(line, kind: .loop)
            let edge = TrailGraph.Edge(line)
            for offset in offsets {
                walker.time = offset / 5
                walker.fix(at: edge.point(at: offset), speed: 5)
            }
            for _ in 0..<20 { walker.fix(at: at(0, 0), speed: 0) }
            #expect(walker.place?.isFinished == true && walker.events.contains(.backAtStart))
        }
    }

    /// Two trails that touch before and after a small gap between them are no stem.
    @Test func aSmallGapBetweenTwoTrailsIsNoStem() {
        let out = [at(0, 0), at(15, 0), at(16.5, 2), at(18, 0), at(60, 0), at(800, 100)]
        let back = [at(800, -100), at(60, 0), at(18, 0), at(16.5, -2), at(15, 0), at(0, 0)]
        let line = out + back
        var walker = Walker(line, kind: .loop)
        walker.fix(at: at(38, 0), speed: 1)
        #expect(abs((walker.place?.total ?? 0) - TrailGraph.Edge(line).length) < 1)
    }

    @Test(arguments: [1.4, 3, 4, 5, 6.8], [5.0, 15]) func aShortLoopIsFinished(speed: Double, accuracy: Double) {
        let square = [at(0, 0), at(40, 0), at(40, 40), at(0, 40), at(0, 0)]
        for line in [square, square.reversed()] {
            var walker = Walker(line, kind: .loop)
            walker.walk(line, speed: speed, accuracy: accuracy)
            for _ in 0..<20 { walker.fix(at: at(0, 0), speed: 0, accuracy: accuracy) }
            #expect(walker.place?.isFinished == true)
        }
    }

    /// The first and the last part of the loop are close together, but not the same.
    @Test(arguments: [false, true]) func aNarrowLoopIsNoStem(isBackwards: Bool) {
        let loop = [at(0, 0), at(700, 350), at(850, 0), at(700, -350), at(0, 0)]
        let narrow = [at(0, 0), at(800, 330), at(800, -330), at(0, 0)]
        let narrower = [at(0, 0), at(800, 100), at(800, -100), at(0, 0)]
        for line in [loop, narrow, narrower] {
            let length = TrailGraph.Edge(line).length
            let way = part(line, 39, length) + part(line, 0, 39).dropFirst()
            var walker = Walker(line, kind: .loop)
            let order = isBackwards ? Array(way.reversed()) : way
            walker.walk(part(order, 0, length - 60))
            #expect(abs((walker.place?.total ?? 0) - length) < 1)
            #expect(near(walker.place?.left, 60) && walker.place?.isFinished == false)
            #expect(!walker.events.contains(.endOfRoute) && !walker.events.contains(.backAtStart))
            walker.walk(part(order, length - 60, length))
            #expect(walker.place?.isFinished == true)
        }
    }

    /// A few steps past the start is where this one ends, and not at the start.
    @Test func aShortSpurPastTheStartIsStillToCome() {
        let line = round + [at(-60, 0)]
        var walker = Walker(line, kind: .oneWay)
        walker.walk(part(line, 0, 2010))
        #expect(!walker.events.contains(.backAtStart) && walker.place?.isFinished == false)
        walker.walk(part(line, 2010, 2060))
        #expect(walker.place?.isFinished == true)
    }

    /// The second round is much shorter than the way from a car can be.
    @Test func aShortSecondRoundIsStillToCome() {
        let first = [at(0, 0), at(200, 0), at(200, 200), at(0, 200), at(0, 0)]
        let second = [at(0, 0), at(-85, 0), at(-85, -85), at(0, -85), at(0, 0)]
        var walker = Walker(first + second.dropFirst(), kind: .loop)
        walker.walk(first)
        #expect(near(walker.place?.left, 340) && walker.tracker.isPassingStart)
        #expect(!walker.events.contains(.backAtStart))
        walker.walk(second)
        #expect(walker.place?.isFinished == true && !walker.tracker.isPassingStart)
        #expect(walker.events.filter { $0 == .backAtStart }.count == 1)
    }

    /// Coming by the start, the hiker strays off. The car being there is no reason to say nothing.
    @Test func strayingOffWhilePassingTheStartIsTold() {
        let right = [at(0, 0), at(300, -200), at(300, 200), at(0, 0)]
        let left = [at(0, 0), at(-300, -200), at(-300, 200), at(0, 0)]
        var walker = Walker(right + left.dropFirst(), kind: .loop)
        walker.walk(right)
        #expect(walker.tracker.isPassingStart && !walker.events.contains(.offTrail))
        walker.walk([at(0, 0), at(0, 54)])
        walker.stand(20)
        #expect(walker.tracker.status == .offTrail && walker.events.contains(.offTrail))
        walker.walk([at(0, 54), at(0, 0)])
        #expect(walker.events.contains(.backOnTrail))
        // At the end the car can be a little off the trail.
        walker.events = []
        walker.walk(left)
        walker.walk([at(0, 0), at(0, 54)])
        walker.stand(20)
        #expect(walker.tracker.status == .offTrail && !walker.events.contains(.offTrail))
    }

    @Test func thereAndBackBegunOnTheWayEndsThere() {
        var walker = Walker(thereAndBack, kind: .thereAndBack)
        walker.walk(part(straight, 800, 2000))
        #expect(near(walker.place?.left, 1200, within: 40))
        walker.walk(part(straight, 2000, 800))
        #expect(walker.place?.isFinished == true)
    }

    @Test func aOneWayRouteCanBeWalkedFromItsEnd() {
        var walker = Walker(straight, kind: .oneWay)
        walker.walk(part(straight, 2000, 1900))
        #expect(near(walker.place?.left, 1900))
        walker.walk(part(straight, 1900, 0))
        #expect(walker.place?.isFinished == true)
    }

    /// A figure of eight comes by its middle three times. Being there is not the end, nor a way to skip a half.
    @Test func aFigureOfEightKeepsItsOrder() {
        let right = [at(0, 0), at(300, -200), at(300, 200), at(0, 0)]
        let left = [at(0, 0), at(-300, -200), at(-300, 200), at(0, 0)]
        let eight = right + left.dropFirst()
        let length = TrailGraph.Edge(eight).length
        var walker = Walker(eight, kind: .loop)
        walker.walk(right, wander: 5)
        #expect(near(walker.place?.left, length / 2, within: 30) && walker.place?.isFinished == false)
        #expect(!walker.events.contains(.backAtStart) && walker.tracker.isPassingStart)
        walker.walk(left, wander: 5)
        #expect(walker.place?.isFinished == true && walker.events.contains(.backAtStart))
        let seen = walker.left.compactMap(\.self)
        #expect(zip(seen, seen.dropFirst()).allSatisfy { abs($1 - $0) <= 45 })
    }

    /// A trail that crosses itself: at the crossing both are equally near.
    @Test func aCrossingChangesNothing() {
        let line = [at(0, 0), at(600, 0), at(600, 300), at(300, 300), at(300, -300)]
        var walker = Walker(line, kind: .oneWay)
        walker.walk(line, wander: 6)
        let left = walker.left.compactMap(\.self)
        #expect(zip(left, left.dropFirst()).allSatisfy { $1 <= $0 + 10 && $1 >= $0 - 40 })
    }

    @Test func aStemBeforeALoopIsWalkedTwice() {
        let stem = [at(-400, 0), at(0, 0)]
        let line = stem + round.dropFirst() + [at(-400, 0)]
        var walker = Walker(line, kind: .loop, trails: [stem, round])
        // Round the loop the other way than the line goes.
        walker.walk(stem + round.reversed().dropFirst() + [at(-400, 0)])
        let left = walker.left.compactMap(\.self)
        #expect(near(left.first, 2800) && near(left[left.count / 2], 1400, within: 40))
        #expect(zip(left, left.dropFirst()).allSatisfy { abs($1 - $0) <= 70 })
        #expect(walker.place?.isFinished == true)
    }

    @Test func aShortCutSkipsWhatItCutsOff() {
        let cut = [at(500, 100), at(0, 100)]
        var walker = Walker(round, kind: .loop, trails: [round, cut])
        walker.walk(part(round, 0, 600))
        #expect(near(walker.place?.left, 1400))
        walker.walk(cut)
        #expect(walker.left.suffix(200).prefix(100).allSatisfy { $0 == nil })
        walker.walk([at(0, 100), at(0, 40)])
        #expect(near(walker.place?.left, 40, within: 30))
    }

    @Test func offTheRouteItLeadsBackToWhereItWasLeft() {
        let side = [at(800, 0), at(800, 600)]
        var walker = Walker(straight, kind: .oneWay, trails: [straight, side])
        walker.walk(part(straight, 0, 800))
        walker.walk(part(side, 0, 200))
        #expect(walker.isOff && walker.place == nil && walker.tracker.status == .onTrail)
        #expect(walker.events.filter { $0 == .offRoute }.count == 1)
        guard case .off(let way?) = walker.tracker.onRoute else { return #expect(Bool(false)) }
        #expect(near(way.length, 180, within: 30))
        walker.walk(part(side, 200, 0))
        walker.walk(part(straight, 800, 900))
        #expect(near(walker.place?.left, 1100))
        #expect(!walker.events.contains(.offTrail))
    }

    @Test func beforeTheRouteNothingIsSaid() {
        let side = [at(800, 600), at(800, 0)]
        var walker = Walker(straight, kind: .oneWay, trails: [straight, side])
        walker.walk(part(side, 0, 500))
        #expect(walker.tracker.onRoute == nil && !walker.events.contains(.offRoute))
        #expect(walker.tracker.ahead.map { $0.count } == 1)
        walker.walk(part(side, 500, 600))
        walker.walk(part(straight, 800, 1000))
        #expect(near(walker.place?.left, 1000))
    }

    @Test func saysNothingWithoutGPSAndAfterItUntilThereIsANewPlace() {
        var walker = Walker(thereAndBack, kind: .thereAndBack)
        walker.walk(part(straight, 0, 900))
        walker.events += walker.tracker.tick(at: walker.time + 30)
        #expect(walker.tracker.status == .gpsLost && walker.tracker.onRoute == nil)
        // Walked on for five minutes unseen.
        walker.time += 300
        walker.walk(part(straight, 1300, 1330))
        #expect(near(walker.place?.left, 4000 - 1330, within: 30))
    }

    @Test func aBreakChangesNothing() {
        var walker = Walker(thereAndBack, kind: .thereAndBack)
        walker.walk(part(straight, 0, 900))
        walker.tracker.pause(at: walker.time)
        #expect(walker.tracker.onRoute == nil)
        walker.time += 3600
        walker.tracker.goOn(at: walker.time)
        #expect(walker.tracker.onRoute == nil)
        walker.walk(part(straight, 905, 1000))
        #expect(near(walker.place?.left, 3000))
        // Ten minutes at the hiker's own pace, which is faster than the rule, and none of the break.
        #expect(near(walker.place?.time, 2920, within: 60))
    }

    /// Saved hikes are replayed through it.
    @Test func theSameFixesGiveTheSamePlace() {
        var walker = Walker(thereAndBack, kind: .thereAndBack)
        walker.walk(thereAndBack.dropLast() + [at(700, 0)], wander: 9)
        var again = HikeTracker(
            graph: TrailGraph(lines: [thereAndBack]), startedAt: 0,
            course: RouteCourse(thereAndBack, kind: .thereAndBack))
        var plain = HikeTracker(graph: TrailGraph(lines: [thereAndBack]), startedAt: 0)
        for fix in walker.fixes {
            again.ingest(fix)
            plain.ingest(fix)
        }
        #expect(again.onRoute == walker.tracker.onRoute && again.onRoute != nil)
        // And a route changes nothing about the hike.
        #expect(plain.distance == again.distance && plain.path == again.path && plain.onRoute == nil)
        again.resume(at: walker.time)
        #expect(again.onRoute == nil)
    }

    /// What the fixes change may not depend on when the app was opened again.
    @Test func openingTheAppAgainChangesNothing() {
        let round = [at(0, 0), at(500, 0), at(500, 500), at(0, 500), at(0, 0)]
        let more = [at(500, 0), at(1200, 0)]
        let course = RouteCourse(round, kind: .loop)
        var walker = Walker(round, kind: .loop, trails: [round, more])
        // Off along the other trail, back, and on.
        walker.walk([at(0, 0), at(700, 0), at(500, 0), at(500, 500), at(0, 500), at(0, 20)])
        for opened in [300, 480, 520, 640, 900] {
            var other = HikeTracker(graph: TrailGraph(lines: [round, more]), startedAt: 0, course: course)
            for (i, fix) in walker.fixes.enumerated() {
                // The first ones after that are from while the app was closed.
                if i == opened { other.resume(at: fix.t + 60) }
                other.ingest(fix)
            }
            #expect(other.onRoute == walker.tracker.onRoute, "\(opened)")
            #expect(other.ahead == walker.tracker.ahead && other.isBackAtStart == walker.tracker.isBackAtStart)
            #expect(other.isAtEnd == walker.tracker.isAtEnd)
        }
        #expect(walker.events.filter { $0 == .offRoute }.count == 1)
    }

    /// Off the route while the app was closed: told once GPS has found the hiker, if it is still so.
    @Test(arguments: [false, true]) func offTheRouteIsToldWhenItIsStillSo(isBack: Bool) {
        let route = [at(0, 0), at(500, 0), at(500, 500)]
        var walker = Walker(route, kind: .oneWay, trails: [route, [at(500, 0), at(1200, 0)]])
        var warnings = Warnings()
        walker.walk([at(0, 0), at(490, 0)])
        walker.tracker.resume(at: walker.time + 1000)
        var told: [HikeTracker.Event] = []
        func hear() { told += warnings.toTell(walker.events, by: walker.tracker); walker.events = [] }
        walker.events = []
        walker.walk([at(490, 0), at(700, 0)])
        #expect(walker.events == [.offRoute])
        hear()
        #expect(told == [])
        walker.time += 1000
        for _ in 0..<15 {
            walker.fix(at: isBack ? at(300, 0) : at(700, 0), speed: 0)
            hear()
        }
        #expect(told == (isBack ? [] : [.offRoute]))
    }

    @Test func poorGPSDoesNotMoveIt() {
        var walker = Walker(thereAndBack, kind: .thereAndBack)
        walker.walk(part(straight, 0, 1000))
        for i in 0..<40 {
            walker.fix(at: at(1000 + 25 * sin(Double(i)), 20 * cos(Double(i) * 1.3)), speed: 0, accuracy: 35)
        }
        #expect(near(walker.place?.left, 3000, within: 60))
        walker.walk(part(straight, 1000, 1100))
        #expect(near(walker.place?.left, 2900))
    }
}

struct WalkingPaceTests {
    /// 2 mph is 0.894 m/s.
    @Test func beginsWithTheRuleAndLearnsTheHikersOwn() {
        var walker = Walker(straight, kind: .oneWay)
        walker.walk(part(straight, 0, 20))
        #expect(near(walker.place?.time, 1980 / 0.894, within: 60))
        #expect(walker.place?.isClimbKnown == false)
        // Half an hour at half the speed of the rule.
        walker.walk(part(straight, 20, 800), speed: 0.55)
        let own = 1200 / 0.55
        let rule = 1200 / 0.894
        let time = walker.place?.time ?? 0
        #expect(time > rule * 1.15 && time < own * 0.95)
    }

    @Test func restsDoNotCount() {
        var walker = Walker(straight, kind: .oneWay)
        walker.walk(part(straight, 0, 600))
        let before = walker.place?.time ?? 0
        walker.stand(1200)
        #expect(near(walker.place?.time, before, within: 30))
    }

    @Test func theClimbInTheDataCounts() {
        let miles = 2000 / 1609.344
        let course = RouteCourse(straight, kind: .oneWay, walk: .init(kind: .nearLoop, miles: miles, climbFeet: 1000))
        #expect(
            near(course?.forecast(for: .rule)?.time, (miles / 2 + 0.5) * 3600, within: 1)
                && course?.isClimbKnown == true)
    }

    /// Ten miles there and back, joined two miles in: six are left, and only their share of the climb, from the first step.
    @Test(arguments: [false, true]) func onlyTheClimbOfWhatIsLeftCounts(isProfileKnown: Bool) throws {
        let mile = 1609.344
        let out = [at(0, 0), at(5 * mile, 0)]
        let line = out + [at(0, 0)]
        var course = try #require(
            RouteCourse(line, kind: .thereAndBack, walk: .init(kind: .thereAndBack, miles: 10, climbFeet: 2000)))
        if isProfileKnown {
            // The same everywhere.
            course.climbBetween = { Climb(up: ($1 - $0) * 0.03788, down: ($1 - $0) * 0.03788) }
        }
        var tracker = HikeTracker(graph: TrailGraph(lines: [out]), startedAt: 0, course: course)
        for t in 0..<200 {
            // As fast as the rule says, hills and all, so that today changes nothing.
            let speed = mile / 0.6 / 3600
            tracker.ingest(fix(Double(t), 2 * mile + Double(t) * speed, 0, speed: speed))
            guard case .on(let place) = tracker.onRoute else { continue }
            let rule = place.left / mile * (0.5 + 0.1) * 3600
            #expect(near(place.time, rule, within: 0.01 * rule), "\(t) s: \(place.time ?? 0) and not \(rule)")
        }
        #expect(tracker.onRoute != nil)
    }

    /// Wherever and whichever way round a course is walked, the parts still ahead are as long as what is left.
    @Test(arguments: [RouteCourse.Kind.loop, .thereAndBack, .oneWay], [0.0, 0.2, 0.7])
    func theWayAheadIsAsLongAsWhatIsLeft(
        kind: RouteCourse.Kind, start: Double
    ) throws {
        let line: [Coordinate] =
            switch kind {
            case .loop: [at(0, 0), at(800, 0), at(800, 800), at(0, 800), at(0, 0)]
            case .thereAndBack: [at(0, 0), at(1600, 0), at(0, 0)]
            case .oneWay: [at(0, 0), at(3200, 0)]
            }
        let course = try #require(RouteCourse(line, kind: kind))
        for isForward in [true, false] {
            var progress = RouteProgress(course: course)
            for t in 0..<2000 {
                var offset = start * course.length + (isForward ? 1.5 : -1.5) * Double(t)
                if kind == .oneWay { offset = min(max(offset, 0), course.length) }
                offset = (offset + course.length).truncatingRemainder(dividingBy: course.length)
                let place = course.path.point(at: offset)
                progress.ingest(
                    GPSFix(
                        t: Double(t), latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5,
                        speed: 1.5))
                guard let left = progress.left else { continue }
                let ahead = progress.partsLeft
                let length = ahead.reduce(0) { $0 + abs($1.to - $1.from) }
                #expect(abs(length - left) < 0.01, "\(isForward) \(t): \(length) of \(left)")
                let ends = ahead.flatMap { [$0.from, $0.to] }
                #expect(ends.allSatisfy { $0 > -0.01 && $0 < course.length + 0.01 }, "\(ahead) of \(course.length)")
            }
        }
    }

    @Test func moreThanADayGivesNoTime() {
        var walker = Walker([at(0, 0), at(40_000, 0)], kind: .oneWay)
        walker.walk([at(0, 0), at(50, 0)])
        #expect(near(walker.place?.left, 39_950) && walker.place?.time == nil)
    }
}
