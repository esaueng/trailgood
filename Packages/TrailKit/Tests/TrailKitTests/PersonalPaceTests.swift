import Foundation
import Testing
import WaterKit

@testable import TrailKit

private let mile = 1609.344

/// A hike in numbers: so many metres at this pace, s for each metre.
private func effort(
    _ day: Int, _ distance: Double = 6000, pace: Double, up: Double = 0, climbing: Double = 0, breaks: Double = 0,
    id: UUID = UUID()
) -> HikeEffort {
    let hill = HikeEffort.Part(
        distance: distance / 2, climb: Climb(up: up, down: 0), time: distance / 2 * pace + up * climbing)
    let level = HikeEffort.Part(distance: distance / 2, time: distance / 2 * pace)
    return HikeEffort(id: id, day: day, parts: [hill, level], hasHeights: up > 0, breaks: breaks)
}

struct PaceLearnerTests {
    @Test func withoutHikesItIsTheRule() {
        #expect(PaceLearner.learn(from: []) == .rule)
        let walk = Hike.Walk(kind: .loop, miles: 4, climbFeet: 1000)
        let forecast = PersonalPace.rule.forecast(for: walk)
        #expect(abs((forecast?.time ?? 0) / 3600 - walk.hours) < 1e-9 && forecast?.breaks == 0)
        #expect(PersonalPace.rule.basis.hikes == 0 && PersonalPace.rule.basis.since == nil)
    }

    /// From hike to hike it comes closer to the hiker, and never goes past them.
    @Test func goesOverSmoothly() {
        let own = 0.8
        var last = PersonalPace.levelRule
        for count in 1...10 {
            let pace = PaceLearner.learn(from: (0..<count).map { effort($0 * 7, pace: own) })
            #expect(pace.level < last + 1e-9 && pace.level > own - 0.001, "\(count): \(pace.level)")
            #expect(last - pace.level < 0.25)
            #expect(pace.basis.hikes == count && pace.basis.distance == Double(count) * 6000)
            last = pace.level
        }
        #expect(last < own * 1.05)
        #expect(PaceLearner.learn(from: [effort(3, pace: own)]).basis.since == "1970-01-04")
    }

    @Test func learnsHillsOnlyFromHills() {
        let flat = PaceLearner.learn(from: (0..<10).map { effort($0, pace: 0.9) })
        #expect(abs(flat.climbing - PersonalPace.climbingRule) < 0.01 && flat.basis.hikesWithHeights == 0)
        let hilly = PaceLearner.learn(from: (0..<10).map { effort($0, pace: 0.9, up: 300, climbing: 9) })
        #expect(hilly.climbing > 7.5 && hilly.climbing < 9.2, "\(hilly.climbing)")
        #expect(abs(hilly.level - 0.9) < 0.06 && hilly.basis.hikesWithHeights == 10)
        #expect(hilly.climbingSpread < flat.climbingSpread)
    }

    /// A walk with a grandchild, a run, a bicycle and a few steps to the lake.
    @Test func oddHikesDoNotSpoilIt() {
        let usual = (0..<6).map { effort($0 * 5, pace: 0.85) }
        let alone = PaceLearner.learn(from: usual)
        for odd in [
            effort(31, 3000, pace: 2.4), effort(31, pace: 0.38), effort(31, pace: 0.2), effort(31, 200, pace: 1),
        ] {
            let pace = PaceLearner.learn(from: usual + [odd])
            #expect(abs(pace.level / alone.level - 1) < 0.03, "\(odd.time / odd.distance): \(pace.level)")
            #expect(pace.basis.hikes == 6)
        }
    }

    @Test func recentHikesCountMore() {
        let slower = PaceLearner.learn(
            from: (0..<5).map { effort($0, pace: 0.8) } + (0..<5).map { effort(1000 + $0, pace: 1) })
        let faster = PaceLearner.learn(
            from: (0..<5).map { effort($0, pace: 1) } + (0..<5).map { effort(1000 + $0, pace: 0.8) })
        #expect(slower.level > 0.94 && faster.level < 0.88, "\(slower.level) \(faster.level)")
    }

    @Test func theOrderOfTheHikesDoesNotMatter() {
        let hikes = (0..<9).map { effort($0 % 4, pace: 0.8 + Double($0) / 30, up: Double($0 * 20), climbing: 5) }
        #expect(PaceLearner.learn(from: hikes) == PaceLearner.learn(from: hikes.reversed()))
    }

    @Test func breaksGrowWithTheWalk() throws {
        let pace = PaceLearner.learn(from: (0..<8).map { effort($0, 12000, pace: 0.9, breaks: 2000) })
        let short = try #require(pace.forecast(for: 2000, climb: nil))
        let long = try #require(pace.forecast(for: 12000, climb: nil))
        #expect(abs(long.breaks - 2000) < 250, "\(long.breaks)")
        #expect(short.breaks / short.walking < long.breaks / long.walking / 2)
        // What is left of them gets less on the way.
        let half = pace.forecast(walking: long.walking / 2, climb: nil, isClimbKnown: true, after: long.walking / 2)
        #expect(half.breaks < long.breaks && half.breaks > long.breaks / 2)
    }

    @Test func theRangeGetsNarrowerAndIsNeverTurnedAround() throws {
        func width(_ forecast: TimeForecast) -> Double { (forecast.longest - forecast.shortest) / forecast.time }
        let rule = try #require(PersonalPace.rule.forecast(for: 8000, climb: Climb(up: 100, down: 100)))
        let own = PaceLearner.learn(from: (0..<8).map { effort($0, 8000, pace: 0.9, up: 100, climbing: 6) })
        let known = try #require(own.forecast(for: 8000, climb: Climb(up: 100, down: 100)))
        #expect(width(known) < width(rule) * 0.8)
        // Hills nobody knows of only make it longer.
        let level = try #require(own.forecast(for: 8000, climb: Climb(up: 0, down: 0)))
        let unknown = try #require(own.forecast(for: 8000, climb: nil))
        #expect(unknown.time == level.time && unknown.shortest == level.shortest && unknown.longest > level.longest)
        #expect(!unknown.isClimbKnown)
        for distance in [0, 1, 100, 5000, 30000.0] {
            for pace in [own, .rule] {
                let forecast = try #require(pace.forecast(for: distance, climb: nil))
                #expect(forecast.shortest <= forecast.time && forecast.time <= forecast.longest)
                #expect(forecast.shortest >= 0 && forecast.longest.isFinite)
            }
        }
        #expect(own.forecast(for: 21 * mile, climb: nil) == nil, "More than a day")
    }

    @Test func whatIsSetByHandReplacesTheLevelPaceOnly() {
        let own = PaceLearner.learn(from: (0..<8).map { effort($0, pace: 0.9, up: 300, climbing: 9, breaks: 900) })
        let set = own.set(byHand: 1.2)
        #expect(set.level == 1.2 && set.climbing == own.climbing && set.resting == own.resting)
        #expect(set.basis.isSetByHand && set.basis.hikes == 8)
        #expect(own.set(byHand: 0.1).level == 3600 / (4.5 * mile) && own.set(byHand: 9).level == 3600 / mile)
        #expect(own.set(byHand: .nan) == own)
    }

    @Test func isQuickWithManyHikes() {
        let hikes = (0..<200).map { effort($0, pace: 0.8 + Double($0 % 7) / 30, up: Double($0), climbing: 5) }
        let clock = ContinuousClock()
        #expect(clock.measure { _ = PaceLearner.learn(from: hikes) } < .milliseconds(500))
    }
}

/// What is in a damaged file, or comes of damaged fixes.
struct ImpossibleNumbersTests {
    @Test(arguments: [Int.max, .min, 1 << 40]) func aDay(day: Int) {
        let usual = (0..<3).map { effort($0, pace: 0.9) }
        #expect(PaceLearner.learn(from: usual + [effort(day, pace: 0.9)]) == PaceLearner.learn(from: usual))
    }

    @Test(arguments: [1e300, .infinity, .nan]) func anEffort(number: Double) {
        let usual = (0..<3).map { effort($0, pace: 0.9) }
        for odd in [
            effort(3, number, pace: 0.9), effort(3, pace: 0.9, up: number, climbing: 0),
            effort(3, pace: 0.9, breaks: number),
        ] { #expect(PaceLearner.learn(from: usual + [odd]) == PaceLearner.learn(from: usual)) }
    }

    /// Numbers that can't be saved would keep all later hikes from being learned from.
    @Test func aHeight() throws {
        let folder = try temporaryFolder()
        let store = HikeStore(root: folder.appending(path: "Hikes"))
        let hike = try ReplayTests.save(0, in: store)
        let fixes = try store.fixes(of: hike).map { fix in
            var fix = fix
            fix.altitude = 1e308
            return fix
        }
        let effort = store.effort(of: hike, fixes)
        #expect(!effort.isWorthLearningFrom)
        #expect(throws: Never.self) { try JSONEncoder().encode(effort) }
    }

    @Test func aPaceSetByHand() throws {
        let store = PaceStore(folder: try temporaryFolder())
        try store.set(byHand: 1.2)
        try store.set(byHand: .nan)
        #expect(store.setByHand == 1.2)
    }
}

struct PaceOnTheTrailTests {
    private static let line = [at(0, 0), at(6000, 0)]

    /// - Parameter isHilly: The second half goes up, a metre for every ten, and the app knows.
    private static func tracker(_ pace: PersonalPace = .rule, isHilly: Bool = false) throws -> HikeTracker {
        var course = try #require(RouteCourse(line, kind: .oneWay))
        if isHilly { course.climbBetween = { Climb(up: max(0, $1 - max($0, 3000)) / 10, down: 0) } }
        return HikeTracker(graph: TrailGraph(lines: [line]), startedAt: 0, course: course, pace: pace)
    }

    /// A fix each second from one place to the other.
    private static func walk(
        _ tracker: inout HikeTracker, _ from: Double, _ to: Double, speed: Double, at start: Double
    )
        -> Double
    {
        var (t, east) = (start, from)
        while east < to {
            tracker.ingest(fix(t, east, 0, speed: speed))
            (t, east) = (t + 1, east + speed)
        }
        return t
    }

    @Test func thePaceNowAndOfTheWholeHike() throws {
        var tracker = try Self.tracker()
        _ = Self.walk(&tracker, 0, 40, speed: 1, at: 0)
        #expect(tracker.currentPace == nil && tracker.averagePace == nil, "Just started")
        var t = Self.walk(&tracker, 40, 600, speed: 1, at: 40)
        #expect(abs(try #require(tracker.currentPace) - 1) < 0.05)
        t = Self.walk(&tracker, 600, 1200, speed: 2, at: t)
        // Two minutes later it is all new, and the average is not.
        #expect(abs(try #require(tracker.currentPace) - 0.5) < 0.03)
        #expect(abs(try #require(tracker.averagePace) - 0.75) < 0.03)
        #expect(abs(tracker.movingTime - 900) < 15)

        // Standing, there is none after a few seconds, and it isn't time on the move.
        for _ in 0..<300 {
            tracker.ingest(fix(t, 1200, 0, speed: 0))
            t += 1
        }
        #expect(tracker.currentPace == nil && abs(tracker.movingTime - 900) < 15)
        #expect(abs(try #require(tracker.averagePace) - 0.75) < 0.03)
        t = Self.walk(&tracker, 1200, 1400, speed: 1, at: t)
        #expect(tracker.currentPace != nil)
        #expect(tracker.tick(at: t + 30) == [.gpsLost] && tracker.currentPace == nil)
        tracker.pause(at: t + 40)
        tracker.goOn(at: t + 50)
        _ = Self.walk(&tracker, 1400, 1420, speed: 1, at: t + 50)
        #expect(tracker.currentPace == nil, "After a break it begins anew")
    }

    @Test func aDriveHasNoPace() throws {
        var tracker = try Self.tracker()
        let t = Self.walk(&tracker, 0, 1000, speed: 1.25, at: 0)
        let (moving, average) = (tracker.movingTime, tracker.averagePace)
        _ = Self.walk(&tracker, 1000, 5000, speed: 15, at: t)
        #expect(tracker.isDriving && tracker.currentPace == nil)
        #expect(abs(tracker.movingTime - moving) < 3 && abs(tracker.averagePace! - average!) < 0.01)
        #expect(tracker.end(at: 1e5).movingTime == tracker.movingTime)
    }

    /// Without a measured speed too, and with steps that GPS can hardly tell.
    @Test(arguments: [(5.0, nil as Double?), (20, 1.2), (12, nil)]) func roughGPSGivesAPaceToo(
        accuracy: Double, speed: Double?
    )
        throws
    {
        var tracker = try Self.tracker()
        var paces: [Double] = []
        for t in 0..<1500 {
            let out = accuracy / 3 * sin(Double(t) / 9)
            tracker.ingest(fix(Double(t), 1.2 * Double(t) + out, out, accuracy: accuracy, speed: speed))
            if t > 300 { paces.append(tracker.currentPace ?? 0) }
        }
        #expect(paces.allSatisfy { abs($0 * 1.2 - 1) < 0.2 }, "\(paces.min() ?? 0) \(paces.max() ?? 0)")
        #expect(abs(try #require(tracker.averagePace) * 1.2 - 1) < 0.06)
    }

    /// The second half goes up. On the first, the average of the whole walk would be too long for what was walked, and
    /// too short for what comes.
    @Test func theTimeLeftKnowsWhereTheHillsAre() throws {
        var known = try Self.tracker(isHilly: true)
        #expect(known.onRoute == nil)
        let speed = 1 / PersonalPace.levelRule
        _ = Self.walk(&known, 0, 2900, speed: speed, at: 0)
        guard case .on(let place) = known.onRoute else { throw CocoaError(.featureUnsupported) }
        let expected = 3100 * PersonalPace.levelRule + 300 * PersonalPace.climbingRule
        #expect(place.isClimbKnown)
        #expect(abs(try #require(place.time) - expected) < 0.03 * expected)
        var unknown = try Self.tracker()
        _ = Self.walk(&unknown, 0, 2900, speed: speed, at: 0)
        guard case .on(let level) = unknown.onRoute else { throw CocoaError(.featureUnsupported) }
        #expect(!level.isClimbKnown)
        #expect(abs(try #require(level.time) - 3100 * PersonalPace.levelRule) < 80)
    }

    /// Up in the first half and down in the second, walked from the end to the beginning.
    @Test func theHeightsAreInTheOrderOfTheWalk() throws {
        let heights = try #require(
            ElevationProfile(heights: (0...300).map { Float($0 < 150 ? $0 : 300 - $0 * 2 / 2) }, length: 6000))
        let course = try #require(RouteCourse(Self.line, kind: .oneWay)).with(heights)
        var tracker = HikeTracker(graph: TrailGraph(lines: [Self.line]), startedAt: 0, course: course)
        #expect(tracker.elevation(heights) == nil, "Not there yet")
        for second in 0..<1800 { tracker.ingest(fix(Double(second), 6000 - Double(second), 0, speed: 1)) }
        let (profile, here) = try #require(tracker.elevation(heights))
        #expect(abs(here - 1800) < 25 && abs(profile.length - 6000) < 1)
        #expect(abs(profile.height(at: here) - heights.height(at: 4200)) < 2)
        #expect(abs(profile.highest.distance - 3000) < 40)
        guard case .on(let place) = tracker.onRoute, let climb = place.climb else {
            Issue.record("No climb")
            return
        }
        // What the dot has still before it is what is still to go up.
        let rest = profile.change(from: here, to: profile.length)
        #expect(abs(climb.up - rest.climb) < 3 && abs(climb.down - rest.descent) < 3 && abs(climb.up - 60) < 5)
        #expect(place.forecast?.isClimbKnown == true)
    }

    /// Only its sum is known, and that doesn't say where on the walk it is.
    @Test func theRestOfTheClimbIsOnlySaidWithHeights() throws {
        var tracker = try Self.tracker()
        _ = Self.walk(&tracker, 0, 400, speed: 1, at: 0)
        guard case .on(let place) = tracker.onRoute else {
            Issue.record("Not on it")
            return
        }
        #expect(place.climb == nil)
    }

    /// Walked back, what went up goes down.
    @Test func hillsAreTheOtherWayRoundOnTheWayBack() throws {
        var course = try #require(RouteCourse(Self.line, kind: .oneWay))
        course.climbBetween = { from, to in from <= to ? Climb(up: to - from, down: 1) : nil }
        #expect(course.climb(along: [(100, 400)]) == Climb(up: 300, down: 1))
        #expect(course.climb(along: [(400, 100)]) == Climb(up: 1, down: 300))
        #expect(course.climb(along: [(0, 100), (300, 200)]) == Climb(up: 101, down: 101))
        #expect(course.climb(along: []) == Climb(up: 0, down: 0))
        // Where it isn't known, what the data says of the whole walk counts.
        course.climbBetween = { from, _ in from < 500 ? Climb(up: 1, down: 0) : nil }
        #expect(course.climb(along: [(0, 100), (600, 700)]) == nil)
        var listed = try #require(
            RouteCourse(Self.line, kind: .oneWay, walk: .init(kind: .nearLoop, miles: 6000 / mile, climbFeet: 1000)))
        listed.climbBetween = { _, _ in nil }
        #expect(abs((listed.climb(along: [(0, 3000)])?.up ?? 0) - 152.4) < 0.1)
    }

    @Test func todayCountsMoreAndMore() throws {
        var pace = PersonalPace.rule
        pace.level = 0.8
        var tracker = try Self.tracker(pace)
        var time = 0.0
        var last = 1.0
        for part in 0..<5 {
            time = Self.walk(&tracker, Double(part) * 1000, Double(part + 1) * 1000, speed: 1, at: time)
            guard case .on(let place) = tracker.onRoute else { throw CocoaError(.featureUnsupported) }
            let factor = try #require(place.time) / (place.left * 0.8)
            #expect(factor > last && factor < 1.25)
            last = factor
        }
        #expect(last > 1.14)
    }
}

struct HikeEffortTests {
    @Test func sumsUpAHike() throws {
        let store = HikeStore(root: try temporaryFolder())
        let hike = try ReplayTests.save(0, in: store)
        let effort = try store.effort(of: hike)
        #expect(effort.isWorthLearningFrom && effort.hasHeights)
        #expect(abs(effort.distance - hike.distance!) < 30 && abs(effort.time - hike.movingTime!) < 30)
        // 400 s of standing. The break lies in that.
        #expect(abs(effort.breaks - 400) < 40, "\(effort.breaks)")
        let up = effort.parts.reduce(0) { $0 + $1.climb.up }
        #expect(abs(up - effort.distance / 41) < 8, "\(up)")
        // No place, and no time of day.
        let text = String(decoding: try JSONEncoder().encode(effort), as: UTF8.self)
        #expect(!text.contains("45.") && !text.contains("83.") && !text.contains("lat"))
        #expect(text.contains("\"day\":"))
    }

    /// The drive home, and the wait for the ferry before it, aren't breaks.
    @Test func aDriveIsNoPartOfIt() throws {
        let store = HikeStore(root: try temporaryFolder())
        let hike = try ReplayTests.save(3, in: store)
        let effort = try store.effort(of: hike)
        #expect(effort.distance < 2800 && effort.breaks < 500 && effort.isWorthLearningFrom)
    }

    @Test func aDayIsWhereTheHikerIs() throws {
        let zone = try #require(TimeZone(identifier: "America/Detroit"))
        // 2026-12-28 at 02:00 in Greenwich.
        #expect(HikeEffort.day(of: 1_798_423_200, in: zone).map(HikeEffort.date) == "2026-12-27")
        for time in [1e30, -1e30, .infinity, .nan, 1e12] { #expect(HikeEffort.day(of: time, in: zone) == nil) }
    }
}

struct PaceStoreTests {
    private let hikes: HikeStore
    private let pace: PaceStore
    private let folder: URL

    init() throws {
        folder = try temporaryFolder()
        hikes = HikeStore(root: folder.appending(path: "Hikes"))
        pace = PaceStore(folder: folder.appending(path: "Pace"))
    }

    private func save(at start: Double) throws -> HikeRecording {
        var hike = try ReplayTests.save(0, in: hikes)
        // Moved to another day. Its fixes stay, and are all after its start when that is 0 or before: others don't count.
        let duration = hike.endedAt! - hike.startedAt
        hike.startedAt = start
        hike.endedAt = start + duration
        try hikes.save(hike)
        return hike
    }

    private var file: URL { folder.appending(path: "Pace/pace.json") }

    private func damage(_ good: String, _ bad: String) throws {
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains(good))
        try text.replacing(good, with: bad).write(to: file, atomically: true, encoding: .utf8)
    }

    @Test func learnsAndForgetsWithTheHikes() throws {
        #expect(pace.pace == .rule && pace.efforts.isEmpty)
        let first = try save(at: 0)
        let second = try save(at: -86400 * 3)
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 2 && pace.pace.level < PersonalPace.levelRule)
        let both = pace.pace
        try pace.update(from: hikes)
        #expect(pace.pace == both)
        try hikes.delete(first)
        try pace.update(from: hikes)
        #expect(pace.efforts.map(\.id) == [second.id] && pace.pace != both)
        try hikes.delete(second)
        try pace.update(from: hikes)
        #expect(pace.pace == .rule)
    }

    @Test func whatIsForgottenIsNotLearnedAgain() throws {
        let old = try save(at: -86400 * 2)
        try pace.update(from: hikes)
        #expect(pace.learned.basis.hikes == 1)
        try pace.set(byHand: 1.3)
        try pace.forget(at: -86400)
        try pace.update(from: hikes)
        #expect(pace.learned == .rule && pace.efforts.isEmpty && pace.setByHand == 1.3)
        #expect(hikes.all() == [old], "The hikes stay")
        // Nothing of any hike is kept, only when that was.
        let text = try String(contentsOf: file, encoding: .utf8)
        let kept = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(kept["forgottenAt"] as? Double == -86400 && (kept["efforts"] as? [Any])?.isEmpty == true)
        #expect(Set(kept.keys) == ["version", "efforts", "twins", "forgottenAt", "byHand"])
        #expect(!text.contains(old.id.uuidString))
        let new = try save(at: 0)
        try pace.update(from: hikes)
        #expect(pace.efforts.map(\.id) == [new.id] && pace.learned.basis.hikes == 1)
        // Again, and it never goes back.
        try pace.forget(at: 10)
        try pace.forget(at: -86400 * 3)
        try pace.update(from: hikes)
        #expect(pace.learned == .rule && pace.saved.forgottenAt == 10)
    }

    @Test func saysWhatItLearnedFromAHike() throws {
        let first = try save(at: -86400 * 3)
        #expect(pace.lesson(of: first.id) == nil, "Not looked at yet")
        try pace.update(from: hikes)
        #expect(
            pace.lesson(of: first.id) == PaceLesson(result: .learned(others: 0), pace: pace.pace, isSetByHand: false))
        let second = try save(at: -86400)
        try pace.update(from: hikes)
        #expect(pace.lesson(of: second.id)?.result == .learned(others: 1))
        // The same hike from the watch.
        let twin = try save(at: -86400)
        try pace.update(from: hikes)
        let results = [second, twin].map { pace.lesson(of: $0.id)?.result }
        #expect(results.contains(.twin) && results.contains(.learned(others: 1)))
        try pace.set(byHand: 1.3)
        let byHand = try #require(pace.lesson(of: first.id))
        #expect(byHand.isSetByHand && byHand.pace.level != 1.3)
        try pace.forget(at: -10)
        try pace.update(from: hikes)
        #expect(pace.lesson(of: first.id) == nil)
        // One that hardly went anywhere.
        var short = HikeRecording(hike: testHike(), startedAt: 0)
        short.end(.init(at: 300, distance: 200))
        try hikes.save(short)
        try pace.update(from: hikes)
        #expect(pace.lesson(of: short.id)?.result == .tooShort)
    }

    /// One with a small child among hikes at the usual pace.
    @Test func saysWhichHikesAreFarOut() {
        let usual = (0..<9).map { effort($0, pace: 0.9) }
        let slow = effort(10, pace: 2.6)
        let counted = PaceLearner.find(from: usual + [slow]).counted
        #expect(counted == Set(usual.map(\.id)))
    }

    @Test func byHandAndBack() throws {
        _ = try save(at: 0)
        try pace.update(from: hikes)
        let learned = pace.pace
        try pace.set(byHand: 1.5)
        #expect(pace.pace.level == 1.5 && pace.pace.basis.isSetByHand && pace.learned == learned)
        try pace.set(byHand: nil)
        #expect(pace.pace == learned)
        try pace.set(byHand: 100)
        #expect(pace.setByHand == PersonalPace.settable.upperBound)
    }

    /// The watch and the iPhone have both recorded it.
    @Test func aHikeRecordedTwiceCountsOnce() throws {
        let one = try save(at: 0)
        var two = try save(at: 60)
        two.distance = one.distance! - 100
        try hikes.save(two)
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 1 && pace.saved.twins == [two.id])
        try hikes.delete(one)
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 1 && pace.saved.twins.isEmpty)
    }

    @Test func aDamagedFileIsMadeAgainAndAnotherVersionToo() throws {
        _ = try save(at: 0)
        try pace.update(from: hikes)
        try pace.set(byHand: 1.2)
        let whole = pace.saved
        for change in [("\"version\":1", "\"version\":9"), ("\"efforts\":[", "\"efforts\":[7,")] {
            try damage(change.0, change.1)
            #expect(pace.efforts.isEmpty && pace.setByHand == 1.2)
            try pace.update(from: hikes)
            #expect(pace.saved == whole)
        }
        try Data("{".utf8).write(to: file)
        try pace.update(from: hikes)
        #expect(pace.learned == whole.learned && pace.setByHand == nil)
    }

    /// The clock was wrong, or the file is damaged. That must not end the app each time it is opened, nor keep it from
    /// learning from the others.
    @Test(arguments: [1e30, -1e30, 1e18, 1e300, -1e12]) func aHikeWithAnImpossibleDateTeachesNothing(start: Double)
        throws
    {
        let good = try save(at: 0)
        try pace.update(from: hikes)
        let before = pace.pace
        _ = try save(at: start)
        try pace.update(from: hikes)
        #expect(pace.pace == before && pace.pace.basis.hikes == 1)
        #expect(!pace.saved.twins.contains(good.id))
    }

    /// The longer one of the two has no fixes any more.
    @Test func aCopyThatTeachesNothingHidesNoOther() throws {
        let phone = try save(at: 0)
        var watch = try save(at: 60)
        watch.distance = phone.distance! - 100
        try hikes.save(watch)
        try FileManager.default.removeItem(at: hikes.folder(of: phone).appending(path: "gps.ndjson.gz"))
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 1 && pace.saved.twins.isEmpty)
        #expect(pace.pace.level < PersonalPace.levelRule)
    }

    /// Its end is damaged, so it seems to go on through all later days.
    @Test(arguments: [1e30, 86400.0 * 400]) func aHikeWithoutAnEndHidesNoLaterOne(end: Double) throws {
        var endless = try save(at: -86400 * 2)
        (endless.endedAt, endless.distance) = (end, 1e5)
        try hikes.save(endless)
        _ = try save(at: -86400)
        try pace.update(from: hikes)
        #expect(pace.saved.twins.isEmpty && pace.pace.basis.hikes == 2)
    }

    /// The watch brings its copies whenever it can: in every order, whatever they say of when the hike ended, and also after
    /// the hike is deleted here.
    @Test(arguments: [false, true]) func noCopyOfAForgottenHikeTeaches(isDeleted: Bool) throws {
        let start = -86400.0 * 3
        let phone = try save(at: start)
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 1)
        try pace.forget(at: start + 86400)
        if isDeleted { try hikes.delete(phone) }
        // The same start and hundreds of days, partly at the same time, and an end before its start.
        let copies = [(0.0, 86400.0 * 400), (-900, 1500), (900, 3000), (1200, -5000)]
        for order in 0..<24 {
            var (left, rest) = (copies, order)
            var saved: [HikeRecording] = []
            for count in [4, 3, 2, 1] {
                let (later, length) = left.remove(at: rest % count)
                rest /= count
                var copy = try save(at: start + later)
                (copy.endedAt, copy.distance) = (copy.startedAt + length, 3000 + 10 * length)
                try hikes.save(copy)
                saved.append(copy)
                try pace.update(from: hikes)
                #expect(pace.pace == .rule && pace.efforts.isEmpty, "\(order)")
            }
            for copy in saved { try hikes.delete(copy) }
        }
        _ = try save(at: 0)
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 1)
    }

    /// Whatever is wrong with the forgotten one, such as an end before its start.
    @Test func aForgottenHikeIsNotInTheWayOfOneLaterThatDay() throws {
        var old = try save(at: -50000)
        old.endedAt = -60000
        try hikes.save(old)
        try pace.forget(at: -40000)
        let new = try save(at: -30000)
        try pace.update(from: hikes)
        #expect(pace.efforts.map(\.id) == [new.id] && pace.pace.basis.hikes == 1)
    }

    @Test(arguments: [
        "\"version\":1": "\"version\":9", "\"efforts\":[": "\"efforts\":[7,", "\"twins\":[": "\"twins\":[7,",
    ])
    func whenAllWasForgottenOutlivesOtherDamage(good: String, bad: String) throws {
        _ = try save(at: -86400 * 2)
        try pace.forget(at: -86400)
        let new = try save(at: 0)
        try pace.update(from: hikes)
        try damage(good, bad)
        #expect(pace.saved.forgottenAt == -86400)
        try pace.update(from: hikes)
        #expect(pace.saved.forgottenAt == -86400 && pace.efforts.map(\.id) == [new.id])
    }

    /// Then nobody knows which hikes were meant, so it is all of them until now.
    @Test(arguments: ["\"soon\"", "null", "[]", "1e30", "1e400", "-", ""]) func whenAllWasForgottenIsLost(
        moment: String
    ) throws {
        _ = try save(at: -86400 * 2)
        try pace.forget(at: -86400)
        _ = try save(at: -1000)
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 1)
        try damage("\"forgottenAt\":-86400", "\"forgottenAt\":\(moment)")
        var pace = pace
        pace.now = { -500 }
        #expect(pace.pace == .rule && pace.efforts.isEmpty)
        try pace.update(from: hikes)
        // From now on that is the moment.
        pace.now = { 5000 }
        #expect(pace.saved.forgottenAt == -500)
        _ = try save(at: 0)
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 1 && pace.saved.forgottenAt == -500)
    }

    /// Such as on a locked phone. It isn't gone, so nothing may be written over it.
    @Test func aFileThatCannotBeReadNowStays() throws {
        _ = try save(at: -86400 * 2)
        try pace.forget(at: -86400)
        let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(throws: (any Error).self) { try pace.update(from: hikes) }
        #expect(throws: (any Error).self) { try pace.set(byHand: 1.2) }
        #expect(throws: (any Error).self) { try pace.forget(at: 0) }
        // Whoever has to know the difference is told that this isn't what was learned.
        #expect(throws: (any Error).self) { try pace.read() }
        #expect(pace.pace == .rule)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == before)
    }

    /// The clock was wrong when it began, or is now.
    @Test func aHikeFromTheFutureWaits() throws {
        _ = try save(at: 0)
        var pace = pace
        pace.now = { -10 }
        try pace.update(from: hikes)
        #expect(pace.efforts.isEmpty)
        pace.now = { 10 }
        try pace.update(from: hikes)
        #expect(pace.pace.basis.hikes == 1)
    }

    /// Only finished hikes, and one that is still going on neither.
    @Test func aHikeUnderWayDoesNotCount() throws {
        try hikes.save(HikeRecording(hike: testHike(), startedAt: 0))
        try pace.update(from: hikes)
        #expect(pace.efforts.isEmpty)
    }
}
