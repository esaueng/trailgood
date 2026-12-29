import SwiftUI
import Testing
import WaterKit

@testable import TrailGoodWatch
@testable import TrailKit

/// The hike screens say what the app knows, whichever of them the hiker has picked.
@MainActor
struct HikeScreenTests {
    private static let small = WatchScreen(size: CGSize(width: 162, height: 197))
    private static let ultra = WatchScreen(size: CGSize(width: 205, height: 251))

    /// Along a hike in the app, and now and then beside it.
    private func walk(_ id: Hike.ID, _ look: (Guidance, WristText, ClosedWalk?) -> Void) async throws {
        let hike = try await hikeInTheApp(id, withHeights: true)
        for line in hike.lines.prefix(6) + hike.lines(.closed).prefix(2) {
            walk(Array(line.prefix(80)), of: hike, isBeside: true, look)
        }
    }

    private func walk(
        _ line: [Coordinate], of hike: Hike, isBeside: Bool, _ look: (Guidance, WristText, ClosedWalk?) -> Void
    ) {
        let graph = TrailGraph(hike: hike)
        for wantsWayBack in [false, true] {
            var tracker = HikeTracker(graph: graph, startedAt: 0, course: hike.course)
            var closed = ClosedWalk(hike)
            var t = 0.0
            for (i, place) in line.enumerated() {
                let north = isBeside && i > 8 && (i / 8).isMultiple(of: 4) ? 0.0009 : 0
                for _ in 0..<4 {
                    t += 8
                    let fix = GPSFix(
                        t: t, latitude: place.latitude + north, longitude: place.longitude, horizontalAccuracy: 5,
                        speed: 1)
                    _ = tracker.ingest(fix)
                    closed?.ingest(fix)
                }
                for facing in [nil, 90.0] {
                    let guidance = Guidance(
                        tracker, on: hike, facing: facing, wantsWayBack: wantsWayBack, walksOn: false)
                    look(guidance, WristText(guidance, estimate(guidance), facing: facing), closed)
                }
            }
        }
    }

    private func estimate(_ guidance: Guidance) -> Estimate? { guidance.forecast.map { Estimate($0, at: 0) } }

    @Test func theChoiceIsKept() throws {
        let name = "test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let choice = Setting<HikeScreen>("hikeScreen", in: defaults) { .ring }
        #expect(choice.value == .ring)
        for look in HikeScreen.allCases {
            choice.value = look
            #expect(Setting<HikeScreen>("hikeScreen", in: defaults) { .ring }.value == look)
        }
        // One of a later version, which this one doesn't know.
        defaults.set(Data("\"globe\"".utf8), forKey: "hikeScreen")
        #expect(Setting<HikeScreen>("hikeScreen", in: defaults) { .ring }.value == .ring)
    }

    /// Where a part is closed every one of the three says so, all along.
    @Test(arguments: ["high-country-pathway", "chassell-to-houghton-trail"])
    func aClosedPartIsOnEveryScreen(id: Hike.ID) async throws {
        var said: Set<String> = []
        try await walk(id) { guidance, text, closed in
            guard guidance.hasClosedPart, guidance.now != .paused else { return }
            let words = HikeWords(text, guidance, self.estimate(guidance), closedIn: closed?.closedAhead)
            #expect(
                words.closed != nil || text.saysClosed, "\(text.spoken)")
            #expect(words.spoken.localizedCaseInsensitiveContains("closed"), "\(words.spoken)")
            // What the wrist said before is said as before.
            if let closed = text.closed { #expect(words.closed == closed) }
            words.closed.map { _ = said.insert(String($0.prefix(9))) }
            // It never sounds like a length to walk.
            if text.closed == nil, guidance.hasClosedPart {
                #expect(words.short != "left" && words.note?.hasPrefix("left") != true)
            }
        }
        #expect(!said.isEmpty)
    }

    /// Long before the closed part it says how far that is, and only while that is known.
    @Test func theWayToAClosedPartIsCounted() async throws {
        var times = 0
        try await walk("chassell-to-houghton-trail") { guidance, text, _ in
            guard guidance.hasClosedPart, !text.saysClosed else { return }
            times += 1
            let near = HikeWords(text, guidance, self.estimate(guidance), closedIn: 1127)
            #expect(near.closed?.hasPrefix("Closed in 0.7") == true, "\(near.spoken)")
            #expect(HikeWords(text, guidance, self.estimate(guidance)).closed == "Partly closed")
        }
        #expect(times > 5)
    }

    /// All of them are read from the same words, and none is lost on the way.
    @Test func theWordsAreThoseOfTheWrist() async throws {
        var times = 0
        try await walk("cedar-run-nature-trail") { guidance, text, _ in
            let words = HikeWords(text, guidance, self.estimate(guidance))
            #expect(words.number == text.number && [words.header, words.title].contains(text.title))
            #expect(words.note == text.note && words.stacked.title == text.title && words.stacked.header == nil)
            guard let time = words.time else { return }
            times += 1
            // A time is always an estimate, and one for level ground has no room to say so.
            #expect(words.timeName?.contains("about") == true && !time.isEmpty && words.short != nil)
            #expect(guidance.forecast?.isClimbKnown == true)
        }
        #expect(times > 5)
    }

    /// Heights are only read for the hike that is walked.
    @Test func aHikeOnTheWatchHasItsClimb() async throws {
        for id in ["sleeping-bear-point-trail", "cedar-run-nature-trail"] {
            #expect(try await hikeInTheApp(id).heights == nil)
            let hike = try await hikeInTheApp(id, withHeights: true)
            #expect(hike.course.flatMap(hike.elevation(along:)) != nil)
        }
    }

    @Test func lastSeen() {
        #expect(HikeWords.lastSeen(30) == "Last seen a moment ago")
        #expect(
            HikeWords.lastSeen(65) == "Last seen 1\u{00A0}min ago"
                && HikeWords.lastSeen(179) == "Last seen 2\u{00A0}min ago")
    }

    /// Everything that is wrong has the whole screen once, and what is closed stays there.
    @Test(arguments: ["high-country-pathway", "chippewa-hills-pathway", "cedar-run-nature-trail"])
    func everyWarningHasTheWholeScreen(id: Hike.ID) async throws {
        var found: Set<Loud> = []
        try await walk(id) { guidance, text, _ in
            let loud = Loud(guidance, text)
            #expect((loud != nil) == (text.tone == .amber || text.tone == .red), "\(text.spoken)")
            if text.tone == .red { #expect(loud?.stays == true) }
            if let loud { found.insert(loud) }
        }
        #expect(found.contains(.offTrail) || id != "cedar-run-nature-trail")
        #expect(found.contains(.closedTrail) == (id == "chippewa-hills-pathway"))
        if id == "high-country-pathway" { #expect(found.contains(.onClosed) || found.contains(.closedAhead)) }
        #expect(!Loud.offTrail.stays && !Loud.caution("Battery low").stays && Loud.closedNearby.stays)
    }

    /// Off the trail, that the way there goes past a closed part is another thing to know than where the trail is.
    @Test func aClosedPartInTheWayIsNews() async throws {
        func at(_ east: Double, _ north: Double) -> Coordinate {
            Coordinate(latitude: 45 + north / 111_195, longitude: -84 + east / (111_195 * cos(45 * .pi / 180)))
        }
        // It goes there and comes back 60 m beside that. From the middle on the way back is closed.
        let shut = [at(500, 60), at(0, 60)]
        var hike = try await hikeInTheApp("cedar-run-nature-trail")
        hike.lines = [[at(0, 0), at(1000, 0), at(1000, 60), at(500, 60), at(0, 60)]]
        hike.sections = [.init(kind: .closed, lines: [shut])]
        (hike.access.status, hike.access.isPlaced) = (.partlyClosed, true)
        var tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0)
        var time = 0.0
        /// What is wrong after a while there.
        func stand(_ east: Double, _ north: Double) throws -> (wrong: Wrong, text: WristText, now: Guidance.Now) {
            let place = at(east, north)
            for _ in 0..<12 {
                time += 5
                _ = tracker.ingest(
                    GPSFix(
                        t: time, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5, speed: 1))
            }
            let guidance = Guidance(tracker, on: hike, facing: 90, wantsWayBack: false, walksOn: false)
            let text = WristText(guidance, nil, facing: 90)
            return (try #require(Wrong(guidance, text), "\(text.spoken)"), text, guidance.now)
        }
        for east in stride(from: 100.0, through: 300, by: 20) {
            let place = at(east, 0)
            time += 15
            _ = tracker.ingest(
                GPSFix(t: time, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5, speed: 1.3)
            )
        }
        // South of it nothing is in the way, and north of it the closed part is.
        let plain = try stand(300, -120)
        #expect(plain.wrong.what == .offTrail && plain.wrong.closed == nil, "\(plain.text.spoken)")
        let past = try stand(250, 150)
        guard case .offTrail(.pastClosed) = past.now else {
            Issue.record("\(past.now)")
            return
        }
        #expect(past.text.note?.contains("Stay off that part") == true && past.text.title == plain.text.title)
        #expect(past.wrong.what == .offTrail && past.wrong.closed == .inTheWay && !past.wrong.stays)
        // As the screen is told of them.
        var loud = Loudness()
        loud.note(plain.wrong.what, adding: plain.wrong.closed, stays: plain.wrong.stays, isSeen: true, at: 0)
        #expect(loud.look(at: 10) == .edge)
        loud.note(past.wrong.what, adding: past.wrong.closed, stays: past.wrong.stays, isSeen: true, at: 10)
        #expect(loud.look(at: 14) == .whole && loud.look(at: 15) == .edge)
        loud.note(plain.wrong.what, adding: plain.wrong.closed, stays: plain.wrong.stays, isSeen: true, at: 16)
        #expect(loud.look(at: 16) == .edge)
    }

    /// The way back over what was walked is on the ring, for real trails too.
    @Test(arguments: ["cedar-run-nature-trail", "sleeping-bear-point-trail"])
    func theWayBackIsOnTheRing(id: Hike.ID) async throws {
        let hike = try await hikeInTheApp(id)
        let course = try #require(hike.course)
        for isForward in [true, false] {
            var tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0, course: course)
            var ways: [WalkLine.Way?] = []
            for i in 0..<Int(course.total / 10) {
                let place = course.place(at: isForward ? Double(i) * 10 : course.total - Double(i) * 10)
                _ = tracker.ingest(
                    GPSFix(
                        t: Double(i) * 8, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5,
                        speed: 1.2))
                guard case .on(let place) = tracker.onRoute, let back = tracker.wayBack, back.length > 100,
                    let ahead = tracker.ahead
                else { continue }
                let line = WalkLine(here: 1 - place.left / place.total)
                ways.append(line.way(back: back, of: place.total, ahead: ahead, on: course))
            }
            #expect(ways.count > 40)
            #expect(Double(ways.count { $0 == nil }) < 0.05 * Double(ways.count), "\(ways)")
            // First back, and once past the middle on.
            let first = try #require(ways.firstIndex(of: .toEnd))
            #expect((ways.count * 2 / 5...ways.count * 3 / 5).contains(first), "\(first) of \(ways.count)")
            #expect(ways[..<first].allSatisfy { $0 != .toEnd } && ways[first...].allSatisfy { $0 != .toStart })
        }
    }

    /// On the smallest watch and with the largest text, everything a screen says is on it.
    @Test func nothingIsCutOffOnTheSmallestWatch() async throws {
        var all: [HikeWords] = []
        for id in ["high-country-pathway", "chassell-to-houghton-trail", "cedar-run-nature-trail"] {
            try await walk(id) { guidance, text, closed in
                guard text.tone != .red else { return }
                let words = HikeWords(text, guidance, self.estimate(guidance), closedIn: closed?.closedAhead).stacked
                if !all.contains(where: {
                    $0.title == words.title && $0.note == words.note && ($0.closed == nil) == (words.closed == nil)
                }) {
                    all.append(words)
                }
            }
        }
        #expect(all.count > 5)
        let screen = Self.small
        // Between the clock and the lower edge.
        let room = screen.height - screen.clock.maxY - 15
        for words in all {
            for size in [DynamicTypeSize.large, .accessibility5] {
                for isInTwo in [false, true] {
                    let view = HikeWordsView(words: words, isInTwo: isInTwo, limits: .smallest)
                        .frame(width: screen.width - 34).environment(\.dynamicTypeSize, size)
                        .environment(\.screen, screen)
                    let height = try #require(ImageRenderer(content: view).uiImage).size.height
                    #expect(height <= room, "\(words.spoken)")
                }
            }
        }
    }

    @Test func theRingShowsWhatIsKnown() {
        let ground = MapGround(nil)
        func ring(_ change: (inout HikeFace) -> Void) -> RingView.Shown {
            var text = WristText(.off)
            text = WristText(.denied)
            var face = HikeFace(words: HikeWords(text, nil, nil), map: HikeMap(ground: ground))
            change(&face)
            return face.ring
        }
        #expect(ring { _ in } == .toward(turn: nil))
        let line = WalkLine(here: 0.4, closed: [0.6...0.7])
        #expect(ring { $0.line = line } == .walk(line, .onward))
        // Nobody has come to the walk yet: it is not all still ahead of them.
        #expect(ring { $0.line = WalkLine() } == .toward(turn: nil))
        #expect(ring { $0.line = WalkLine(closed: [0.6...0.7]) } == .walk(WalkLine(closed: [0.6...0.7]), .onward))
        #expect(ring { ($0.line, $0.edge) = (line, .red) } == .warning(.stop))
    }

    /// With the wrist down it is only drawn again for another word, or once the hiker is somewhere else.
    @Test func theDimmedScreenIsDrawnRarely() {
        let still = StillFace()
        let ground = MapGround(nil)
        func face(north: Double, _ issue: HikeSession.Issue = .off, isDimmed: Bool = true) -> HikeFace {
            var face = HikeFace(words: HikeWords(WristText(issue), nil, nil), map: HikeMap(ground: ground))
            face.map.me = .init(place: Coordinate(latitude: 45 + north / 111_195, longitude: -84))
            face.isDimmed = isDimmed
            return still.face(face)
        }
        let first = face(north: 0).map.me
        #expect(face(north: 20).map.me == first)
        #expect(face(north: 40).map.me != first)
        let there = face(north: 50).map.me
        #expect(face(north: 55, .denied).map.me != there)
        // With the wrist up it always is.
        #expect(face(north: 56, .denied, isDimmed: false).map.me?.place.latitude ?? 0 > 45 + 55.5 / 111_195)
    }

    @Test(arguments: [9, 12]) func theHeaderIsNextToTheClock(hour: Int) throws {
        let time = try #require(Calendar.current.date(bySettingHour: hour, minute: 34, second: 0, of: .now))
        var words = HikeWords(WristText(.off), nil, nil)
        for screen in [Self.small, Self.ultra] {
            for header in ["On the trail", "Off the trail", "No GPS"] {
                (words.header, words.title) = (header, nil)
                #expect(HikeHeader.fits(words, on: screen, isRinged: true, at: time), "\(header)")
            }
            words.header = "Not on the trail yet, so far"
            #expect(!HikeHeader.fits(words, on: screen, isRinged: false, at: time))
            let clock = screen.clock(at: time)
            #expect(clock.maxX < screen.width && clock.minX > screen.width / 2)
        }
    }
}
