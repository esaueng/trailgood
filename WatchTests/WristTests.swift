import Foundation
import OSLog
import SwiftUI
import Testing
import TrailKit
import WatchKit
import WaterKit

@testable import TrailGoodWatch

/// The face says less than the band on the phone, but nothing about a closed trail may be lost by that.
@MainActor
struct WristTests {
    /// Walks along every line of a hike, now and then beside it, and looks at every face on the way.
    private func walk(_ id: Hike.ID, _ look: (Guidance, Double?) -> Void) async throws {
        let hike = try await hikeInTheApp(id)
        let graph = TrailGraph(hike: hike)
        for line in hike.lines.prefix(12) {
            for wantsWayBack in [false, true] {
                var tracker = HikeTracker(graph: graph, startedAt: 0, course: hike.course)
                var t = 0.0
                for (i, place) in line.prefix(80).enumerated() {
                    // Every fourth time a little north of the trail, for long enough to count.
                    let north = (i / 8).isMultiple(of: 4) && i > 8 ? 0.0009 : 0
                    for _ in 0..<4 {
                        t += 8
                        _ = tracker.ingest(
                            GPSFix(
                                t: t, latitude: place.latitude + north, longitude: place.longitude,
                                horizontalAccuracy: 5, speed: 1))
                    }
                    for facing in [nil, 90.0] {
                        look(
                            Guidance(tracker, on: hike, facing: facing, wantsWayBack: wantsWayBack, walksOn: false),
                            facing)
                    }
                }
            }
        }
    }

    @Test(arguments: ["high-country-pathway", "chippewa-hills-pathway", "cedar-run-nature-trail"])
    func whatThePhoneSaysAboutAClosureTheWatchSaysToo(id: Hike.ID) async throws {
        var faces = 0
        var closed = 0
        try await walk(id) { guidance, facing in
            let band = BandText(guidance, nil)
            let wrist = WristText(guidance, nil, facing: facing)
            faces += 1
            #expect(wrist.tone == band.tone)
            let isAboutClosure =
                [band.title, band.line ?? "", BandText.nearby(guidance) ?? ""].joined()
                .localizedCaseInsensitiveContains("closed")
            guard isAboutClosure else { return }
            closed += 1
            #expect(wrist.spoken.localizedCaseInsensitiveContains("closed"), "\(band.title), \(band.line ?? "")")
            // Close to a closed part nobody follows a rough arrow.
            if guidance.isNearClosed, guidance.now == .onTrail { #expect(wrist.sign != .arrow) }
        }
        #expect(faces > 50)
        if id != "cedar-run-nature-trail" { #expect(closed > 0) }
    }

    /// On the smallest watch and with the largest text, everything a face says is in sight without scrolling.
    @Test func nothingIsCutOffOnTheSmallestWatch() async throws {
        var faces: [WristText] = []
        for id in ["high-country-pathway", "cedar-run-nature-trail"] {
            try await walk(id) { guidance, facing in
                let face = WristText(guidance, nil, facing: facing)
                if !faces.contains(where: { $0.title == face.title && $0.note == face.note && $0.closed == face.closed }
                ) {
                    faces.append(face)
                }
            }
        }
        #expect(faces.count > 5)
        for face in faces {
            for size in [DynamicTypeSize.large, .accessibility5] { try fits(face, size) }
        }
    }

    private func fits(_ face: WristText, _ size: DynamicTypeSize) throws {
        // What is closed has a button under it.
        let words = FaceWords(text: face, isDimmed: false, height: 197, limits: .least) {
            if face.tone == .red { Button("Way back") {}.buttonStyle(.main) }
        }
        .frame(width: 150).environment(\.dynamicTypeSize, size)
        let height = try #require(ImageRenderer(content: words).uiImage).size.height
        let screen = WatchScreen(size: CGSize(width: 162, height: 197))
        #expect(height <= 197 - screen.clock.maxY - 2 - FaceWords<EmptyView>.atBottom, "\(face.spoken)")
    }

    /// On the phone the way back has a time. Without its climb that is one for level ground, and has to say so.
    @Test(arguments: [false, true]) func theTimeOfTheWayBackSaysWhenItIsForLevelGround(isClimbKnown: Bool) async throws
    {
        let hike = try await hikeInTheApp("high-country-pathway")
        let line = try #require(hike.lines.max { $0.count < $1.count })
        var tracker = HikeTracker(graph: TrailGraph(lines: [line]), startedAt: 0)
        var times = 0
        for (i, place) in line.prefix(200).enumerated() {
            tracker.ingest(
                GPSFix(
                    t: Double(i) * 20, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5,
                    speed: 1))
            for wantsWayBack in [false, true] {
                let guidance = Guidance(
                    tracker, on: hike, facing: 90, wantsWayBack: wantsWayBack, walksOn: false,
                    climbAlong: { _ in isClimbKnown ? Climb(up: 10, down: 10) : nil })
                guard let forecast = guidance.forecast else { continue }
                let line = try #require(BandText(guidance, Estimate(forecast, at: 0)).line)
                guard line.contains("there at about") else { continue }
                times += 1
                #expect(line.contains(" on level ground, there at about") == !isClimbKnown, "\(line)")
            }
        }
        #expect(times > 5)
    }

    /// What comes later has the face while all is well, and never says it in place of something about the trail.
    @Test func whatComesLaterIsSaidWhileAllIsWell() async throws {
        var said = 0
        try await walk("high-country-pathway") { guidance, facing in
            var later = guidance
            later.caution = .battery(0.25, back: 2100)
            let (face, usual) = (WristText(later, nil, facing: facing), WristText(guidance, nil, facing: facing))
            if face.title == "Battery low" {
                said += 1
                #expect(face.number == "25%" && face.tone == .amber && face.sign == nil && usual.tone == .green)
                #expect(usual.closed == nil && !guidance.isNearClosed)
            } else {
                #expect(face.title == usual.title && face.tone == usual.tone && face.closed == usual.closed)
            }
        }
        #expect(said > 0)
    }

    /// Without a trail, by a closed one and over it, and after a gap in which nobody knows where the hiker went.
    @Test func withoutATrailTheFaceSaysTheSameAsThePhone() throws {
        let hike = Hike.withoutTrail(named: "Hike")
        let closed = [Coordinate(latitude: 45.004, longitude: -83.51), Coordinate(latitude: 45.004, longitude: -83.49)]
        var tracker = HikeTracker(withoutTrailFrom: 0)
        tracker.lookOut(on: TrailGraph(lines: [closed], closed: [closed]))
        var titles: Set<String> = []
        var faces: [WristText] = []
        for second in stride(from: 0.0, through: 1200, by: 4) {
            // A kilometre further on after the gap, and 15 minutes later.
            let gap = second > 900 ? 1000.0 : 0
            tracker.ingest(
                GPSFix(
                    t: second + gap, latitude: 45 + (second + gap) / 111_195, longitude: -83.5, horizontalAccuracy: 5,
                    speed: 1))
            for wantsWayBack in [false, true] {
                let guidance = Guidance(tracker, on: hike, facing: 0, wantsWayBack: wantsWayBack, walksOn: false)
                let (band, wrist) = (BandText(guidance, nil), WristText(guidance, nil, facing: 0))
                #expect(wrist.tone == band.tone)
                let said = [band.title, band.line ?? "", BandText.nearby(guidance) ?? ""].joined()
                if said.localizedCaseInsensitiveContains("closed") {
                    #expect(wrist.spoken.localizedCaseInsensitiveContains("closed"), "\(said)")
                }
                if guidance.isNearClosed, !wantsWayBack { #expect(wrist.sign != .arrow) }
                titles.insert(wrist.title)
                if !faces.contains(where: { $0.title == wrist.title && $0.note == wrist.note }) { faces.append(wrist) }
            }
        }
        #expect(titles.isSuperset(of: ["Hiking", "Closed part nearby", "This part is closed", "Turn around"]))
        #expect(faces.contains { $0.note?.hasSuffix(", in a straight line") == true })
        for face in faces {
            for size in [DynamicTypeSize.large, .accessibility5] { try fits(face, size) }
        }
    }

    /// Health only replaces a workout with one of a greater version.
    @Test func aHikeThatWentOnReplacesItsFirstWorkout() {
        var hike = HikeRecording(hike: .withoutTrail(named: ""), startedAt: 1000)
        hike.endedAt = 1000
        let none = WristWorkout.version(of: hike)
        hike.endedAt = 4000
        let first = WristWorkout.version(of: hike)
        hike.endedAt = 4100
        #expect(none == 1 && first > none && WristWorkout.version(of: hike) > first)
    }

    /// The next hike can begin while Health still has the workout of the last one. What that measures isn't of the next.
    @Test func aWorkoutStaysOfTheHikeThatBeganIt() async {
        let hikes = [0.0, 60].map {
            HikeRecording(hike: .withoutTrail(named: ""), startedAt: Date.now.timeIntervalSince1970 - 120 + $0)
        }
        let workout = WristWorkout()
        // Not on a watch where Health isn't allowed.
        await workout.begin { hikes[0] }
        #expect(workout.hike == (workout.isRunning ? hikes[0].id : nil))
        if workout.isRunning {
            await workout.begin { hikes[1] }
            #expect(workout.hike == hikes[0].id)
            // The next one can be over, or dropped, before that is saved.
            #expect(workout.isOf(hikes[0]) && !workout.isOf(hikes[1]))
            #expect(await workout.finish(hikes[1], track: []) == nil)
            workout.discard(hikes[1])
            #expect(workout.hike == hikes[0].id)
        }
        workout.discard(hikes[0])
        #expect(workout.hike == nil && !workout.isRunning)
        #expect(!workout.isOf(hikes[0]))
    }

    /// Health gives a workout back without its hike. iPhone and watch can each have begun one in the same second.
    @Test func aWorkoutTakenBackIsOfTheHikeThatWasNoted() throws {
        let defaults = try #require(UserDefaults(suiteName: "app.trailgood.tests"))
        defer { defaults.removePersistentDomain(forName: "app.trailgood.tests") }
        #expect(WristWorkout.noted(at: 1000, in: defaults) == nil)
        let hike = HikeRecording(hike: .withoutTrail(named: ""), startedAt: 1000)
        WristWorkout.note(hike, in: defaults)
        #expect(WristWorkout.noted(at: 1000.4, in: defaults) == hike.id)
        // Of an older version of the app, which noted nothing.
        #expect(WristWorkout.noted(at: 5000, in: defaults) == nil)
    }

    /// Health can take minutes to say what is allowed. Nothing waits for that on the main thread, and no workout begins for a
    /// hike that is over by then.
    @Test(arguments: [true, false]) func nothingHangsWithHealth(isOver: Bool) async throws {
        let answer = DispatchSemaphore(value: 0)
        let workout = WristWorkout { _ in
            // Not for good, if it is asked on the main thread after all.
            _ = answer.wait(timeout: .now() + 20)
            return false
        }
        var hike: HikeRecording? = HikeRecording(
            hike: .withoutTrail(named: ""), startedAt: Date.now.timeIntervalSince1970)
        let start = ContinuousClock.now
        let beginning = Task { await workout.begin { hike } }
        try await Task.sleep(for: .milliseconds(100))
        #expect(ContinuousClock.now - start < .seconds(10))
        #expect(workout.problem == nil && !workout.isRunning)
        workout.isLate()
        #expect(workout.problem == .noAnswer)
        if isOver { hike = nil }
        answer.signal()
        await beginning.value
        #expect(workout.problem == (isOver ? nil : .notAllowed) && !workout.isRunning)
    }

    /// The answer for a hike that is over says nothing about the next one, which still waits.
    @Test func theNextHikeStillSaysThatHealthIsSilent() async {
        let (first, second) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let workout = WristWorkout { _ in
            let isFirst = asked.withLock { count in
                count += 1
                return count == 1
            }
            _ = (isFirst ? first : second).wait(timeout: .now() + 20)
            return false
        }
        let next = HikeRecording(hike: .withoutTrail(named: ""), startedAt: Date.now.timeIntervalSince1970)
        let over = Task { await workout.begin { nil } }
        let beginning = Task { await workout.begin { next } }
        await Task.yield()
        workout.isLate()
        first.signal()
        await over.value
        #expect(workout.problem == .noAnswer)
        second.signal()
        await beginning.value
        #expect(workout.problem == .notAllowed)
    }

    @Test func theTapsCanBeToldApart() {
        let all: [Announcer.Taps] = [.closed, .offTrail, .lost, .arrived, .turn]
        let patterns = all.map { $0.pattern.map(\.tap) }
        #expect(Set(patterns).count == all.count)
        // A closed part begins with a long one, and off the trail has none.
        #expect(patterns[0].first == .notification && !patterns[1].contains(.notification))
    }

    /// Off the trail and close to a closed part at the same fix, or a moment later. The closed part goes first, and the other one is
    /// neither lost nor said to be given before it was.
    @Test(arguments: [0, 1]) func aWarningThatIsCutOffComesAfterwards(played: Int) async throws {
        var (taps, given): ([WKHapticType], [Announcer.Taps]) = ([], [])
        let queue = TapQueue(wait: { _ in try await Task.sleep(for: .milliseconds(50)) }) { taps.append($0) }
        queue.add(.offTrail) { given.append(.offTrail) }
        while taps.count < played { try await Task.sleep(for: .milliseconds(5)) }
        queue.add(.closed) {
            #expect(taps.suffix(4) == Announcer.Taps.closed.pattern.map(\.tap)[...])
            given.append(.closed)
        }
        #expect(given.isEmpty)
        while given.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(given == [.closed, .offTrail])
        let all = (Announcer.Taps.closed.pattern + Announcer.Taps.offTrail.pattern).map(\.tap)
        #expect(taps == Array(repeating: .directionUp, count: played) + all)
    }

    /// The wrist goes down before a warning's turn has come, or while it is played. Then it comes as a notification, and right away.
    /// Only what was played to the end is given by taps.
    @Test(arguments: 0...5) func aWarningGoesItsOtherWayOnceTheWristIsDown(played: Int) async throws {
        var (taps, given, shown): ([WKHapticType], [Announcer.Taps], [Announcer.Taps]) = ([], [], [])
        var isUp = true
        var queue: TapQueue?
        queue = TapQueue(mayTap: { isUp }, wait: { _ in try await Task.sleep(for: .milliseconds(20)) }) {
            taps.append($0)
            if taps.count == played {
                isUp = false
                // As watchOS says it, in a moment of its own.
                Task { queue?.look() }
            }
        }
        for warning in [Announcer.Taps.closed, .offTrail] {
            queue?.add(warning) {
                given.append(warning)
            } otherwise: {
                shown.append(warning)
            }
        }
        if played == 0 { isUp = false }
        for _ in 0..<200 where given.count + shown.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(taps.count == played)
        #expect(given == (played < 4 ? [] : [.closed]))
        #expect(shown == (played < 4 ? [.closed, .offTrail] : [.offTrail]))
    }

    /// The wrist goes down just when the last tap was played, before the queue has gone on.
    @Test(arguments: [Announcer.Taps.closed, .offTrail, .lost, .arrived])
    func whatWasPlayedDoesNotComeTwice(warning: Announcer.Taps) async throws {
        var (given, shown) = (0, 0)
        var isUp = true
        var queue: TapQueue?
        queue = TapQueue(mayTap: { isUp }, wait: { _ in }) { _ in }
        queue?.add(warning) {
            given += 1
            isUp = false
            queue?.look()
        } otherwise: {
            shown += 1
        }
        while given + shown == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(given == 1 && shown == 0)
    }

    /// watchOS can stop the app right after it has said that the wrist goes down. So nothing may be left for later.
    @Test(arguments: [0, 1, 4]) func nothingIsLeftForAfterTheWristIsDown(played: Int) async throws {
        var (taps, given, shown): (Int, [Announcer.Taps], [Announcer.Taps]) = (0, [], [])
        var isUp = true
        let queue = TapQueue(mayTap: { isUp }, wait: { _ in try await Task.sleep(for: .milliseconds(100)) }) { _ in
            taps += 1
        }
        func add(_ warning: Announcer.Taps) {
            queue.add(warning) {
                given.append(warning)
            } otherwise: {
                shown.append(warning)
            }
        }
        for warning in [Announcer.Taps.closed, .offTrail, .lost] { add(warning) }
        while taps < played { try await Task.sleep(for: .milliseconds(5)) }
        isUp = false
        queue.look()
        // In the same moment, without waiting for anything.
        #expect(given + shown == [.closed, .offTrail, .lost] && given.count == (played < 4 ? 0 : 1))
        // One that comes now doesn't wait either.
        add(.arrived)
        #expect(shown.last == .arrived)
        try await Task.sleep(for: .milliseconds(300))
        #expect(taps == played && given.count + shown.count == 4)
        // And the next time all is as before.
        isUp = true
        add(.arrived)
        while given.last != .arrived { try await Task.sleep(for: .milliseconds(5)) }
        #expect(taps == played + 1 && given.count + shown.count == 5)
    }
}

/// Health is asked before a hike, and it doesn't always answer.
struct SoonTests {
    @Test func anAnswerIsTaken() async {
        #expect(await soon(.seconds(60)) { 4 } == 4)
    }

    /// Work that can't be called off either.
    @Test func nobodyWaitsForOneThatNeverComes() async {
        let (never, end) = AsyncStream.makeStream(of: Void.self)
        let start = ContinuousClock.now
        let answer = await soon(.milliseconds(200)) {
            await Task.detached { for await _ in never {} }.value
            return 4
        }
        #expect(answer == nil && ContinuousClock.now - start < .seconds(20))
        end.finish()
    }
}
