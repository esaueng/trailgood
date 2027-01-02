import SwiftUI
import Testing
import WatchKit
import WaterKit

@testable import TrailGoodWatch
@testable import TrailKit

/// The next turn on the watch: in few words, in sight on every screen, and never together with a warning.
@MainActor
struct TurnsOnTheWristTests {
    private static let ways: [Turns.Way] = [.left, .right, .keepLeft, .keepRight, .straight, .around, .look]
    private static let small = WatchScreen(size: CGSize(width: 162, height: 197))

    /// Along a real walk, a part of it.
    private func guidance(
        _ way: Turns.Way?, in distance: Double = 0, onto: String? = nil, caution: Caution? = nil
    ) async throws -> Guidance {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let course = try #require(hike.course)
        var tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0, course: course)
        for i in 0..<60 {
            let place = course.place(at: Double(i) * 10)
            _ = tracker.ingest(
                GPSFix(
                    t: Double(i) * 8, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5,
                    speed: 1.2))
        }
        var guidance = Guidance(tracker, on: hike, facing: 90, wantsWayBack: false, walksOn: false)
        guidance.caution = caution
        let place = try #require(tracker.lastFix?.coordinate)
        guidance.turn = way.map { NextTurn(way: $0, distance: distance, onto: onto, place: place) }
        return guidance
    }

    private func words(_ guidance: Guidance) -> HikeWords {
        HikeWords(
            WristText(guidance, guidance.forecast.map { Estimate($0, at: 0) }, facing: 90), guidance,
            guidance.forecast.map { Estimate($0, at: 0) })
    }

    /// From far away the number stays what is left, and the arrow with its distance is next to the clock.
    @Test func farAwayItIsNextToTheClock() async throws {
        let (usual, far) = (words(try await guidance(nil)), words(try await guidance(.left, in: 400)))
        #expect(usual.isCalm && usual.text.ahead == nil && !usual.text.isTurn)
        #expect(far.isCalm && far.number == usual.number && far.note == usual.note && far.time == usual.time)
        #expect(far.text.ahead?.arrow == -90 && far.text.ahead?.distance == Units.short(400))
        #expect(far.text.sign == .tick && far.spoken.hasPrefix("Left in "))
    }

    /// Close to it that is what the number says, with nothing else to read.
    @Test func closeToItItHasTheNumber() async throws {
        for way in Self.ways {
            let near = words(try await guidance(way, in: 60))
            #expect(near.text.isTurn && near.isCalm && near.number == Units.short(60) && near.time == nil)
            #expect(near.text.ahead == nil && near.text.tone == .green)
            #expect((near.text.sign == .arrow) == (way != .look))
        }
        #expect(words(try await guidance(.left, in: 60)).note == "turn left")
        #expect(
            words(try await guidance(.keepRight, in: 60, onto: "Shore Trail")).note == "keep right onto Shore Trail")
        #expect(words(try await guidance(.look, in: 60)).note == "look at the map")
    }

    @Test func aWarningGoesFirst() async throws {
        let low = try await guidance(.right, in: 60, caution: .battery(0.1, back: 2100))
        let text = WristText(low, nil, facing: 90)
        #expect(text.title == "Battery low" && text.number == "10%" && text.tone == .amber && text.sign == nil)
        #expect(text.note?.hasPrefix("Right in ") == true && !text.isTurn && text.ahead == nil)
    }

    /// A turn is no warning, so it doesn't take the whole screen.
    @Test func itNeverTakesTheScreen() async throws {
        for way in Self.ways {
            for distance in [400.0, 60, 5] {
                let guidance = try await guidance(way, in: distance)
                let text = WristText(guidance, nil, facing: 90)
                #expect(Loud(guidance, text) == nil && Wrong(guidance, text) == nil, "\(way) \(distance)")
            }
        }
    }

    /// On the smallest watch and with the largest text, everything a turn says is in sight without scrolling.
    @Test func nothingIsCutOffOnTheSmallestWatch() async throws {
        let screen = Self.small
        let room = screen.height - screen.clock.maxY - 15
        for way in Self.ways {
            for onto in [nil, "High Country Pathway"] {
                let words = words(try await guidance(way, in: 60, onto: onto))
                for size in [DynamicTypeSize.large, .accessibility5] {
                    let view = HikeWordsView(words: words, isInTwo: true, turn: words.text.turn, limits: .smallest)
                        .frame(width: screen.width - 34).environment(\.dynamicTypeSize, size)
                        .environment(\.screen, screen)
                    let height = try #require(ImageRenderer(content: view).uiImage).size.height
                    #expect(height <= room, "\(words.spoken)")
                }
            }
        }
    }

    /// Without a compass nobody knows which way somebody faces who stands still. With north up all of a sudden, the arrow and the line
    /// would point to different sides.
    @Test func theMapStaysTurnedTheWayItWas() async throws {
        let hike = try await hikeInTheApp("cedar-run-nature-trail")
        let ground = MapGround(hike)
        let place = try #require(hike.course?.place(at: 300))
        func picture(_ facing: Double?, last: Double?) throws -> Data {
            var map = HikeMap(ground: ground)
            // Without the sign for the hiker, which does say what is known.
            map.me = DrawnMap.Me(place: place, facing: facing, lastFacing: last, isOld: true)
            let view = map.drawn(.around(scale: 0.36, height: 0.5)).frame(width: 162, height: 197)
            return try #require(ImageRenderer(content: view).uiImage?.pngData())
        }
        let walking = try picture(120, last: 120)
        #expect(try picture(nil, last: 120) == walking)
        #expect(try picture(nil, last: nil) != walking)
        #expect(try picture(nil, last: nil) == picture(0, last: 0))
    }

    // MARK: The tap

    /// It is felt and heard when nothing else is.
    @Test func itsTapIsPlayedAlone() async throws {
        var (taps, given): ([WKHapticType], Int) = ([], 0)
        let queue = TapQueue(wait: { _ in try await Task.sleep(for: .milliseconds(20)) }) { taps.append($0) }
        queue.add(.turn) { given += 1 }
        while given == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(taps == Announcer.Taps.turn.pattern.map(\.tap))
    }

    /// While a warning is played, or waits, a turn isn't. Nor does it come afterwards, when it can be too late.
    @Test(arguments: [Announcer.Taps.closed, .offTrail, .lost, .arrived])
    func itNeverComesWithAWarning(warning: Announcer.Taps) async throws {
        var (taps, given, turns): ([WKHapticType], Int, Int) = ([], 0, 0)
        let queue = TapQueue(wait: { _ in try await Task.sleep(for: .milliseconds(30)) }) { taps.append($0) }
        queue.add(warning) { given += 1 }
        queue.add(.turn) {
            turns += 1
        } otherwise: {
            turns += 1
        }
        while given == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(taps == warning.pattern.map(\.tap) && turns == 0)
    }

    /// A warning that comes during a turn's tap doesn't wait for it, and is played whole.
    @Test(arguments: [Announcer.Taps.closed, .offTrail, .lost, .arrived])
    func aWarningCutsItOff(warning: Announcer.Taps) async throws {
        var (taps, given, turns): ([WKHapticType], Int, Int) = ([], 0, 0)
        // So long that it would never end by itself.
        var isFirst = true
        let queue = TapQueue(
            wait: { _ in
                let wait = isFirst ? Duration.seconds(60) : .milliseconds(10)
                isFirst = false
                try await Task.sleep(for: wait)
            }
        ) { taps.append($0) }
        queue.add(.turn) { turns += 1 }
        while taps.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        queue.add(warning) { given += 1 }
        for _ in 0..<400 where given == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(given == 1 && turns == 0)
        #expect(taps == (Announcer.Taps.turn.pattern + warning.pattern).map(\.tap))
    }
}
