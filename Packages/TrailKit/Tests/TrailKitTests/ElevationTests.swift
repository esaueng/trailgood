import Foundation
import Testing

@testable import TrailKit

/// Heights as the data writes them: in half metres, each as the difference to the one before.
func heightText(_ lines: [[Double]]) -> String {
    lines.map { line in
        var (text, last) = ("", 0)
        for height in line {
            let value = Int((height * 2).rounded())
            var bits = value < last ? ~((value - last) << 1) : (value - last) << 1
            last = value
            while bits >= 0x20 {
                text.unicodeScalars.append(.init(UInt8(bits & 0x1F | 0x20) + 63))
                bits >>= 5
            }
            text.unicodeScalars.append(.init(UInt8(bits) + 63))
        }
        return text
    }.joined(separator: " ")
}

/// Heights every 20 m or less along lines, over ground that is a function of the metres east.
func ground(_ lines: [[Coordinate]], _ height: (Double) -> Double) -> String {
    let east = at(1000, 0).longitude - at(0, 0).longitude
    return heightText(
        lines.map { line in
            let edge = TrailGraph.Edge(line)
            let steps = max(Int((edge.length / 20).rounded(.up)), 1)
            return (0...steps).map {
                let place = edge.point(at: edge.length * Double($0) / Double(steps))
                return height((place.longitude - at(0, 0).longitude) / east * 1000)
            }
        })
}

private func hike(_ lines: [[Coordinate]], _ height: ((Double) -> Double)?) -> Hike {
    var hike = testHike(lines)
    hike.heights = height.map { TrailHeights(lines: lines, text: ground(lines, $0)) }
    return hike
}

private func profile(_ heights: [Float], step: Double = 20) throws -> ElevationProfile {
    try #require(ElevationProfile(heights: heights, length: Double(heights.count - 1) * step))
}

struct TrailHeightsTests {
    /// The example in the README of TrailGood Data.
    @Test func theDataIsReadAsItIsDescribed() {
        #expect(TrailHeights.decode("cXAE@  iXp@", lines: 3) == [[201, 201.5, 203, 202.5], nil, [202.5, 190]])
        #expect(
            TrailHeights.decode(heightText([[201, 201.5], [], [180, 250]]), lines: 3) == [
                [201, 201.5], nil, [180, 250],
            ])
        #expect(TrailHeights.decode("", lines: 1) == [nil])
    }

    /// A line too many, one height alone, a number that doesn't end, what isn't a number, and a place in the sky.
    @Test(arguments: [
        "cXAE@ iXp@ iXp@", "cXAE@", "cX iXp@", "cXAE iX_", "cX\nE iXp@", "cX é", "~~~~~~~~~~~~~~?A iXp@",
        "cX~~~~? iXp@", "_ibE?  iXp@",
    ])
    func whatIsDamagedIsUnknown(_ text: String) { #expect(TrailHeights.decode(text, lines: 2) == nil) }

    /// A damaged file can be millions of characters long. None of it is kept, nor even read, beyond what the lines can have.
    @Test(arguments: [" ", "?? ", "?"])
    func whatIsTooLongIsNotReadToItsEnd(_ part: String) {
        var read = 0
        let endless = sequence(state: 0) { index -> UInt8? in
            read += 1
            defer { index += 1 }
            return read > 1_000_000 ? nil : Array(part.utf8)[index % part.utf8.count]
        }
        #expect(TrailHeights.decode(bytes: endless, lines: 2) == nil)
        #expect(read <= TrailHeights.most + 1)
    }

    /// Each line has no more than one can have, and all of them together far more than a hike.
    @Test func manyLinesTogetherAreNotReadToTheirEnd() {
        var read = 0
        let endless = sequence(state: 0) { index -> UInt8? in
            read += 1
            defer { index += 1 }
            return read > 3_000_000 ? nil : UInt8(ascii: index % 1001 == 1000 ? " " : "?")
        }
        #expect(TrailHeights.decode(bytes: endless, lines: 2000) == nil)
        #expect(read <= TrailHeights.mostInAll * 1001 / 1000 + 1)
        // As many as there may be are read.
        let line = String(repeating: "?", count: TrailHeights.most)
        let full = Array(repeating: line, count: TrailHeights.mostInAll / TrailHeights.most)
        #expect(TrailHeights.decode(full.joined(separator: " "), lines: full.count)?.count == full.count)
        #expect(TrailHeights.decode((full + ["??"]).joined(separator: " "), lines: full.count + 1) == nil)
    }

    @Test func aLineOverSeveralTrailsHasTheirHeights() throws {
        // They meet, the last one with a gap of 8 m, and one is drawn the other way.
        let lines = [[at(0, 0), at(500, 0)], [at(1000, 0), at(500, 0)], [at(1008, 0), at(1500, 0)]]
        let hike = hike(lines) { 200 + $0 / 10 }
        let there = try #require(hike.elevation(along: [at(0, 0), at(500, 0), at(1000, 0), at(1008, 0), at(1500, 0)]))
        #expect(abs(there.length - 1500) < 2)
        for distance in stride(from: 0.0, through: 1500, by: 50) {
            #expect(abs(there.height(at: distance) - 200 - distance / 10) < 0.6, "\(distance)")
        }
        let back = try #require(hike.elevation(along: [at(1200, 0), at(300, 0)]))
        #expect(abs(back.height(at: 0) - 320) < 0.6 && abs(back.height(at: 900) - 230) < 0.6)
        #expect(back.climb == 0 && abs(back.descent - 90) < 5)
    }

    @Test func whatIsUnknownIsNeverZero() {
        let lines = [[at(0, 0), at(500, 0)], [at(500, 0), at(1000, 0)]]
        #expect(hike(lines, nil).elevation(along: lines[0]) == nil)
        #expect(hike(lines, nil).relief == nil)
        var hike = hike(lines) { _ in 200 }
        hike.heights = TrailHeights(lines: lines, text: heightText([[200, 210], []]))
        #expect(hike.elevation(along: [at(0, 0), at(480, 0)]) != nil)
        #expect(hike.elevation(along: [at(0, 0), at(600, 0)]) == nil)
        #expect(hike.elevation(along: [at(0, 0), at(0, 300)]) == nil)  // not on a trail
        #expect(hike.relief == nil)
        hike.heights = TrailHeights(lines: lines, text: "nonsense")
        #expect(hike.elevation(along: lines[0]) == nil && hike.relief == nil)
    }

    /// A stretch without heights that lies between two of the places where the profile takes one.
    @Test(arguments: [(102.0, 106.0), (101, 102), (1, 3), (0, 0.4), (198.8, 200)])
    func aShortUnknownStretchIsNotSteppedOver(_ from: Double, _ to: Double) throws {
        let line = [at(0, 0), at(200, 0)]
        let ends = [0, from, to, 200].map { at($0, 0) }
        let lines = zip(ends, ends.dropFirst()).map { [$0, $1] }.filter { $0[0] != $0[1] }
        let texts = lines.map { $0[0] == at(from, 0) ? [] : $0[0] == at(0, 0) ? [200.0, 200] : [220, 220] }
        var hike = testHike(lines)
        hike.heights = TrailHeights(lines: lines, text: heightText(texts))
        #expect(hike.elevation(along: line) == nil)
        #expect(hike.elevation(along: [at(to + 1, 0), at(from + (to - from) / 2, 0)]) == nil)
        if from > 20 { #expect(hike.elevation(along: [at(0, 0), at(from - 1, 0)])?.climb == 0) }
    }

    /// Where a trail with heights crosses one without, those of the first are still known.
    @Test func crossingAnUnknownTrailLeavesTheHeightsKnown() throws {
        let lines = [[at(0, 0), at(300, 0)], [at(150, -200), at(150, 200)], [at(300, 0), at(500, 20)]]
        var hike = testHike(lines)
        hike.heights = TrailHeights(lines: lines, text: heightText([[200, 230], [], []]))
        let profile = try #require(hike.elevation(along: lines[0]))
        #expect(abs(profile.height(at: 150) - 215) < 0.1)
        #expect(hike.elevation(along: [at(0, 0), at(150, 0), at(150, 100)]) == nil)
    }

    /// Both hikes draw the trail they share, and only one has its heights.
    @Test func aSharedTrailIsKnownWhenEitherHikeKnowsIt() throws {
        let line = [at(0, 0), at(300, 0)]
        var (empty, known) = (testHike([line]), testHike([line]))
        empty.heights = TrailHeights(lines: [line], text: "")
        known.heights = TrailHeights(lines: [line], text: heightText([[200, 230]]))
        for order in [[empty, known], [known, empty], [testHike([line]), known]] {
            let profile = ElevationProfile(along: line, over: try #require(TrailHeights(of: order)))
            #expect(abs(try #require(profile).height(at: 150) - 215) < 0.1)
        }
    }

    @Test func aTrailSystemSaysHowHighAndHowHilly() throws {
        let lines = [[at(0, 0), at(600, 0)], [at(600, 0), at(1200, 0)], [at(1200, 0), at(1205, 0)]]
        let relief = try #require(hike(lines) { $0 < 600 ? 200 : 200 + ($0 - 600) / 5 }.relief)
        #expect(relief.lowest == 200 && relief.highest == 321)
        #expect(relief.highestPlace.distance(to: at(1205, 0)) < 1)
        #expect(abs(relief.averageGrade - 0.1) < 0.005 && abs(relief.steepShare - 0.5) < 0.02)
        #expect(relief.hilliness == .steep)
        let flat = try #require(hike(lines) { _ in 180 }.relief)
        #expect(flat.averageGrade == 0 && flat.hilliness == .flat)
        // Two feet of trail aren't steep because their heights are rounded.
        #expect(hike([[at(0, 0), at(4, 0)]]) { 200 + $0 / 4 }.relief == nil)
    }

    /// Short lines, as between two junctions, are trails too.
    @Test func shortLinesCountInHowHilly() throws {
        let short = (0..<10).map { [at(40 + 20 * Double($0), 0), at(60 + 20 * Double($0), 0)] }
        let lines = [[at(0, 0), at(40, 0)]] + short
        let relief = try #require(hike(lines) { 200 + min($0, 40) / 4 }.relief)
        #expect(abs(relief.steepShare - 40.0 / 240) < 0.01 && abs(relief.averageGrade - 10.0 / 240) < 0.002)
        // As steep all the way.
        let hill = try #require(hike(lines) { 200 + $0 / 4 }.relief)
        #expect(hill.steepShare > 0.99 && abs(hill.averageGrade - 0.25) < 0.03)
        // Half a metre from one end to the other can be the rounding.
        var flat = testHike([[at(0, 0), at(40, 0)]] + [[at(40, 0), at(44, 0)]])
        flat.heights = TrailHeights(lines: flat.lines, text: heightText([[200, 200, 200], [200, 200.5]]))
        #expect(flat.relief?.steepShare == 0 && flat.relief?.averageGrade == 0)
        // Together they are long enough, also without a long one.
        let many = try #require(hike(short) { 200 + $0 / 4 }.relief)
        #expect(many.steepShare > 0.99 && many.hilliness == .steep && many.averageGrade <= 0.25)
    }
}

struct ElevationProfileTests {
    /// The same numbers as `climb` in elevation.py of TrailGood Data gives for them, both ways.
    @Test func climbsAreCountedAsInTheData() throws {
        let text = "w[GGAAACAEBEAC?@AA@@ADF?DHDBFHB?BD@?B?ABB??CB@@DAC?GECEE@EE@CAEAAC?C?C@EA@ACCFA?BD?D@?FDF@A"
        let heights = try #require(TrailHeights.decode(text, lines: 1)?.first ?? nil)
        let profile = try profile(heights)
        #expect(heights.count == 90 && abs(profile.climb - 27.8) < 0.01 && abs(profile.descent - 32.967) < 0.01)
        #expect(profile.lowest.height == 217 && profile.highest.height == 241)
        let back = profile.reversed
        #expect(abs(back.climb - profile.descent) < 0.01 && abs(back.descent - profile.climb) < 0.01)
        #expect(back.lowest.height == 217 && back.reversed.climb == profile.climb)
    }

    @Test func wobblesAreNoClimb() throws {
        let flat = try profile((0..<200).map { 200 + Float($0 % 3) / 2 })
        #expect(flat.climb == 0 && flat.descent == 0)
        let hill = try profile((0...100).map { 200 + Float(min($0, 100 - $0)) })
        // The average takes a little off a peak and off both ends, as in the data.
        #expect(abs(hill.climb - 47.8) < 0.01 && abs(hill.climb - hill.descent) < 0.01)
    }

    /// What is done and what is still ahead are together the whole, wherever the hiker is, and never less than nothing.
    @Test func partsAddUp() throws {
        let profile = try profile((0..<300).map { 250 + 20 * sin(Float($0) / 15) + 3 * sin(Float($0)) })
        var last = ElevationProfile.Change()
        for distance in stride(from: 0, through: profile.length, by: 7) {
            let done = profile.change(from: 0, to: distance)
            let sum = done + profile.change(from: distance, to: profile.length)
            #expect(abs(sum.climb - profile.climb) < 0.01 && abs(sum.descent - profile.descent) < 0.01)
            #expect(done.climb >= last.climb && done.descent >= last.descent)
            #expect(profile.change(from: distance, to: 0) == done.reversed)
            last = done
        }
        #expect(profile.change(from: -50, to: 1e9) == profile.change)
        #expect(profile.change(from: 100, to: 100) == .init())
    }

    @Test func aPartIsAProfileOfItsOwn() throws {
        let profile = try profile((0...100).map { 200 + Float($0) })
        let ahead = try #require(profile.part(from: 500, to: 1510))
        #expect(
            ahead.length == 1010 && abs(ahead.height(at: 0) - 225) < 0.01 && abs(ahead.highest.height - 275.5) < 0.01)
        let back = try #require(profile.part(from: 500, to: 0))
        #expect(back.climb == 0 && back.highest == .init(distance: 0, height: 225))
        #expect(profile.part(from: 300, to: 300) == nil && profile.part(from: 3000, to: 4000) == nil)
        #expect(try #require(profile.part(from: 1000, to: 1005)).length == 5)
    }

    /// A loop begun in its middle goes on over the place where its line begins.
    @Test func aLoopCanBeWalkedFromAnywhereAndEitherWay() throws {
        let line = try profile([0, 10, 20, 30, 40, 30, 20, 10, 0])
        let on = try #require(line.walked(from: 120, for: 160, isForward: true, isClosed: true))
        #expect([0, 40, 60, 100].map(on.height) == [20, 0, 10, 30] && on.length == 160)
        let round = try #require(line.walked(from: 40, for: 160, isForward: false, isClosed: true))
        #expect([0, 40, 60, 100].map(round.height) == [20, 0, 10, 30])
        // One way there is nothing before the beginning.
        let way = try #require(line.walked(from: -20, for: 60, isForward: true, isClosed: false))
        #expect([0, 20, 40, 60].map(way.height) == [0, 0, 10, 20])
        #expect(line.walked(from: 0, for: 0, isForward: true, isClosed: true) == nil)
    }

    @Test func theSteepestStretchIsFound() throws {
        let heights = (0...100).map { index -> Float in
            index < 40 ? 200 : index > 50 ? 180 : 200 - Float(index - 40) * 2
        }
        let profile = try profile(heights)
        let steepest = profile.steepest()
        #expect(abs(steepest.grade + 0.1) < 0.001 && steepest.from >= 800 && steepest.to <= 1000)
        #expect(abs(steepest.to - steepest.from - 100) < 0.01)
        #expect(profile.steepest(over: 1e6).to == profile.length)
    }

    @Test(arguments: [2, 3, 4, 5, 10, 60, 299, 300, 1000])
    func fewerPointsStillShowTheHighestPlace(_ count: Int) throws {
        var heights = (0..<300).map { 250 + 10 * sin(Float($0) / 9) }
        (heights[137], heights[211]) = (290, 190)
        let profile = try profile(heights)
        let points = profile.points(count)
        #expect(points.count <= count && points.count >= min(count - 1, 300))
        #expect(points.first?.distance == 0 && points.last?.distance == profile.length)
        #expect(zip(points, points.dropFirst()).allSatisfy { $0.distance < $1.distance })
        if count >= 4 { #expect(points.contains(profile.highest) && points.contains(profile.lowest)) }
    }

    @Test func nothingIsMadeUpWithoutHeights() {
        #expect(
            ElevationProfile(heights: [], length: 100) == nil && ElevationProfile(heights: [200], length: 100) == nil)
        #expect(ElevationProfile(heights: [200, .nan], length: 100) == nil)
        #expect(ElevationProfile(heights: [200, 200], length: 0) == nil)
    }

    // MARK: Hikes

    @Test func theWalkThereAndBackClimbsBothWays() throws {
        var hike = hike([[at(0, 0), at(2000, 0)]]) { 200 + $0 / 40 }
        hike.walkMiles = 2000 / 1609.344
        let course = try #require(hike.course)
        let profile = try #require(hike.elevation)
        #expect(abs(profile.length - course.length) < 0.01 && abs(profile.length - 4000) < 5)
        #expect(abs(profile.climb - 50) < 3 && abs(profile.climb - profile.descent) < 0.1)
        #expect(abs(profile.highest.distance - 2000) < 25)
        // Half way back, all that is left goes down.
        #expect(profile.change(from: 3000, to: 4000).climb == 0)
        // The app has no profile for a system of trails, nor of an outline.
        hike.shape = .network
        #expect(hike.elevation == nil && hike.relief != nil)
    }

    @Test func aRouteKeepsTheHeightsOfItsTrails() throws {
        let height = { (east: Double) in 200 + east / 20 }
        var (west, east) = (hike([[at(0, 0), at(1000, 0)]], height), hike([[at(1000, 0), at(2000, 0)]], height))
        (west.id, east.id) = ("west", "east")
        let network = TrailNetwork(hikes: [west, east])
        let line = [at(1800, 0), at(200, 0)]
        let drawn = try #require(network.elevation(along: line))
        let plan = network.plan(Route(name: "Down", savedAt: 0, line: line))
        let followed = try #require(plan.hike.elevation)
        for profile in [drawn, followed] {
            #expect(abs(profile.descent - 80) < 5 && profile.climb == 0 && abs(profile.height(at: 0) - 290) < 1)
        }
        // It is about the trails around it, not the route.
        #expect(plan.hike.relief == nil)
        east.heights = nil
        #expect(TrailNetwork(hikes: [west, east]).plan(Route(name: "", savedAt: 0, line: line)).hike.elevation == nil)
        #expect(TrailNetwork(hikes: [east]).elevation(along: line) == nil)
    }

    /// Two trails side by side, and only the other one has heights.
    @Test func aRouteNeverBorrowsTheHeightsOfTheTrailBeside() throws {
        var (known, unknown) = (hike([[at(0, 12), at(300, 12)]]) { _ in 200 }, testHike([[at(0, 0), at(300, 0)]]))
        (known.id, unknown.id) = ("known", "unknown")
        let network = TrailNetwork(hikes: [known, unknown])
        for (line, isKnown) in [([at(50, 0), at(250, 0)], false), ([at(50, 12), at(250, 12)], true)] {
            #expect((network.elevation(along: line) != nil) == isKnown)
            let plan = network.plan(Route(name: "Beside", savedAt: 0, line: line))
            #expect(plan.isReady && (plan.hike.elevation != nil) == isKnown)
        }
        // Of hikes without any, there is nothing to keep.
        let none = TrailNetwork(hikes: [unknown]).plan(Route(name: "", savedAt: 0, line: [at(50, 0), at(250, 0)]))
        #expect(none.hike.heights == nil)
    }
}

struct EditionHeightsTests {
    private func edition(_ change: (inout MadeUpEdition) -> Void) throws -> Edition {
        let made = try MadeUpEdition.make(change)
        return try Edition(AppIndex(signed: made.index, keys: [MadeUpEdition.key]), in: Phone(made).store)
    }

    @Test func aRegionBringsItsHeights() async throws {
        let edition = try edition { $0.heights = ["a": heightText([[200, 260]]), "c": heightText([[]])] }
        try edition.check()
        let a = try #require(await edition.hike("a"))
        let profile = try #require(a.elevation(along: a.lines[0]))
        #expect(abs(profile.height(at: profile.length / 2) - 230) < 0.5)
        #expect(a.relief?.highest == 260)
        // Not in the list, and in it without any.
        for id in ["b", "c"] {
            let hike = try #require(await edition.hike(id))
            #expect(hike.elevation(along: hike.lines[0]) == nil && hike.relief == nil)
        }
        #expect(edition.outline("a")?.heights == nil)
        // What the way back climbs is in the list already.
        #expect(a.climbBackFeet == 40 && edition.outline("a")?.climbBackFeet == 40)
    }

    /// Files from before there were heights, and ones with something else in their place.
    @Test func trailsOpenWithoutHeights() async throws {
        for hasOther in [false, true] {
            let edition = try edition { $0.hasOtherHeights = hasOther }
            try edition.check()
            let hike = try #require(await edition.hike("a"))
            #expect(!hike.lines.isEmpty && hike.heights == nil && hike.elevation == nil)
        }
    }
}
