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

    /// It goes 1,000 m east and comes back 60 m beside that. From the middle on the way back is closed.
    private struct MadeUp {
        var hike: Hike
        private var tracker: HikeTracker
        private var time = 0.0

        /// - Parameter isPlaced: Whether anybody can say where the closed part is.
        init(isPlaced: Bool = true) async throws {
            hike = try await hikeInTheApp("cedar-run-nature-trail")
            hike.lines = [[(0, 0), (1000, 0), (1000, 60), (500, 60), (0, 60)].map(Self.at)]
            hike.sections = isPlaced ? [.init(kind: .closed, lines: [[(500, 60), (0, 60)].map(Self.at)])] : []
            (hike.access.status, hike.access.isPlaced) = (.partlyClosed, isPlaced)
            tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0)
            for east in stride(from: 100.0, through: 300, by: 20) { fix(east, 0, after: 15) }
        }

        private static func at(_ east: Double, _ north: Double) -> Coordinate {
            Coordinate(latitude: 45 + north / 111_195, longitude: -84 + east / (111_195 * cos(45 * .pi / 180)))
        }

        private mutating func fix(_ east: Double, _ north: Double, after seconds: Double) {
            time += seconds
            let place = Self.at(east, north)
            _ = tracker.ingest(
                GPSFix(t: time, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5, speed: 1))
        }

        mutating func stand(_ east: Double, _ north: Double) -> Guidance {
            for _ in 0..<12 { fix(east, north, after: 5) }
            return Guidance(tracker, on: hike, facing: 90, wantsWayBack: false, walksOn: false)
        }
    }

    /// At the first opening it can come while the picker is there.
    @Test func aChoiceFromTheIPhoneMovesOnlyWhatNobodyHasMoved() {
        #expect(HikeScreenPicker.goes(to: .map, isMoved: false) == .map)
        #expect(HikeScreenPicker.goes(to: .map, isMoved: true) == nil)
        #expect(HikeScreenPicker.goes(to: nil, isMoved: false) == nil)
    }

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
            #expect(words.note == text.note)
            if words.isCalm {
                // Only what is well goes without words, and there is something else to read or a sign.
                #expect([.green, .ink].contains(text.tone) && !text.saysClosed && (words.number ?? words.note) != nil)
            } else {
                #expect(words.stacked.title == text.title && words.stacked.header == nil)
            }
            guard let time = words.time else { return }
            times += 1
            // A time is always an estimate, and one for level ground has no room to say so.
            #expect(words.aboutTime == "~\(time)" && words.timeName != nil && !time.isEmpty && words.short != nil)
            // Nor is it lost where there is room for one number only.
            #expect(words.noteWithTime?.contains(", about ") == true, "\(words.noteWithTime ?? "")")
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
        var walk = try await MadeUp()
        /// What is wrong after a while there.
        func stand(_ east: Double, _ north: Double) throws -> (wrong: Wrong, text: WristText, now: Guidance.Now) {
            let guidance = walk.stand(east, north)
            let text = WristText(guidance, nil, facing: 90)
            return (try #require(Wrong(guidance, text), "\(text.spoken)"), text, guidance.now)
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

    /// The other pages have no room for the note, and what is closed is still on them, for the eye too.
    @Test func everyPageShowsThatSomethingIsClosed() async throws {
        var seen: Set<String> = []
        func look(_ guidance: Guidance, _ text: WristText, closedIn: Double? = nil) throws {
            let words = HikeWords(text, guidance, nil, closedIn: closedIn)
            guard Wrong(guidance, text) != nil, words.closed != nil || text.saysClosed,
                !text.title.localizedCaseInsensitiveContains("closed"),
                seen.insert("\(text.title) \(words.closed?.prefix(9) ?? "") \(text.note?.suffix(24) ?? "")").inserted
            else { return }
            for size in [DynamicTypeSize.large, .accessibility5] {
                let view = PageWarning(words: words).environment(\.dynamicTypeSize, size)
                    .environment(\.screen, Self.small)
                #expect(try redPixels(of: view) > 100, "\(words.spoken)")
            }
        }
        var (found, now) = (Set<String>(), [Guidance.Now]())
        for isPlaced in [true, false] {
            var walk = try await MadeUp(isPlaced: isPlaced)
            for (east, north) in [(300.0, -120.0), (250, 150), (460, 160), (480, 170), (490, 180), (495, 200)] {
                let guidance = walk.stand(east, north)
                now.append(guidance.now)
                guard case .offTrail(let to) = guidance.now else { continue }
                switch to {
                case .toward(_, let isCloserPartClosed): found.insert(isCloserPartClosed ? "closer" : "toward")
                case .pastClosed: found.insert("past")
                case .unplacedClosure: found.insert("unplaced")
                case .closed, nil: break
                }
                try look(guidance, WristText(guidance, nil, facing: 90))
            }
            // Something that comes later has the title then.
            var later = walk.stand(300, 0)
            later.caution = .battery(0.1, back: nil)
            try look(later, WristText(later, nil, facing: 90), closedIn: isPlaced ? 1127 : nil)
        }
        #expect(found == ["closer", "toward", "past", "unplaced"], "\(now)")
        #expect(seen.count >= 5, "\(seen)")
        for id in ["high-country-pathway", "chassell-to-houghton-trail"] {
            var all: [(Guidance, WristText)] = []
            try await walk(id) { guidance, text, _ in all.append((guidance, text)) }
            for (guidance, text) in all { try look(guidance, text) }
        }
    }

    /// How many pixels have the red of what is closed.
    private func redPixels(of view: some View) throws -> Int {
        let image = try #require(ImageRenderer(content: view).cgImage)
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        let context = try #require(
            CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: pixels.count, by: 4).count {
            pixels[$0] > 230 && (120...185).contains(pixels[$0 + 1]) && (110...175).contains(pixels[$0 + 2])
        }
    }

    /// In few words, and none of them says more than the screen itself does.
    @Test func whatIsClosedInFewWords() async throws {
        var walk = try await MadeUp()
        func short(_ guidance: Guidance, closedIn: Double? = nil) -> String? {
            HikeWords(WristText(guidance, nil, facing: 90), guidance, nil, closedIn: closedIn).closedInShort
        }
        #expect(short(walk.stand(300, -120)) == "Partly closed")
        #expect(short(walk.stand(250, 150)) == "Past a closed part")
        #expect(short(walk.stand(300, 0), closedIn: 1127)?.hasPrefix("Closed in 0.7") == true)
        // The title says it already.
        let on = walk.stand(250, 60)
        #expect(on.now == .onClosed && short(on) == nil, "\(on.now)")
        var unplaced = try await MadeUp(isPlaced: false)
        #expect(short(unplaced.stand(300, -120)) == "Partly closed")
        // Without a closure there is nothing to add, and no line for it.
        let open = try await hikeInTheApp("cedar-run-nature-trail")
        let quiet = Guidance(
            HikeTracker(graph: TrailGraph(hike: open), startedAt: 0), on: open, facing: nil, wantsWayBack: false,
            walksOn: false)
        let words = HikeWords(WristText(quiet, nil, facing: nil), quiet, nil)
        #expect(words.closedInShort == nil && PageWarning(words, isWrong: false) == nil)
    }

    /// The lines at the top of a page are whole on every watch, in letters of one size that can be read.
    @Test(arguments: Self.screens) func whatIsWrongFitsOnAPage(screen: WatchScreen) throws {
        for size in [DynamicTypeSize.large, .accessibility5] {
            for line in [
                "Closed part nearby", "Closer part closed", "Past a closed part", "Listed as closed", "Partly closed",
                "Closed in 10.7\u{00A0}mi",
            ] {
                let letters = PageWarning.letters(for: ["Off the trail", line], on: screen, size)
                let font = try #require(UIFont(name: "NationalPark-Bold", size: letters))
                let width = (line as NSString).size(withAttributes: [.font: font]).width
                #expect(screen.side(ringed: false) + letters + 4 + width <= screen.width - 8, "\(line)")
                #expect(letters >= 12.5, "\(line)")
            }
        }
    }

    /// 40, 41, 42, 44, 45, 46 and 49 mm.
    private nonisolated static let screens = [
        (162.0, 197.0), (176, 215), (187, 223), (184, 224), (198, 242), (208, 248), (205, 251), (211, 257),
    ].map { WatchScreen(size: CGSize(width: $0.0, height: $0.1)) }

    /// "Way back", "Pause" and "End" are all in sight at once, with every text size and under the longest warning.
    @Test(arguments: Self.screens) func everyButtonIsInSight(screen: WatchScreen) async throws {
        var walk = try await MadeUp()
        let guidance = walk.stand(250, 150)
        let words = HikeWords(WristText(guidance, nil, facing: 90), guidance, nil)
        let warning = try #require(PageWarning(words, isWrong: true))
        #expect(words.closedInShort != nil && words.header != nil)
        for size in [DynamicTypeSize.xSmall, .large, .xLarge, .xxxLarge, .accessibility1, .accessibility5] {
            let top = screen.clock.maxY + screen.between(3, 8) + warning.height(on: screen, size)
            let height = screen.height - top - 15
            for name in ["Way back", "Keep hiking", nil] {
                let main = name.map { HikeButtons.Main(name: $0, symbol: "figure.walk") {} }
                func isInSight(_ look: HikeButtons.Look) throws -> Bool {
                    let tiles = HikeButtons.Tiles(main: main, look: look, height: height, pause: {}, end: {})
                        .fixedSize().dynamicTypeSize(.large).environment(\.screen, screen)
                    let space = try #require(ImageRenderer(content: tiles).uiImage).size
                    // A picture has whole points.
                    return space.width < screen.width - 20 + 1 && space.height < height + 1
                }
                #expect(try isInSight(.least), "\(name ?? "") \(size)")
                // And with a finger's room for each.
                #expect(main == nil || height >= 2 * 44, "\(height)")
                let first = try #require(try HikeButtons.Look.all(for: size).first(where: isInSight))
                #expect(first.words >= 1, "Large text never makes a word smaller")
            }
        }
    }

    /// Two numbers next to each other stay between the edges, also with a long name under one of them.
    @Test(arguments: Self.screens) func twoNumbersStayOnTheScreen(screen: WatchScreen) async throws {
        var walk = try await MadeUp()
        let guidance = walk.stand(250, 150)
        var words = HikeWords(WristText(guidance, nil, facing: 90), guidance, nil)
        let wide = screen.width - 2 * WordsAtTheBottom.side(on: screen, isRinged: true)
        for (number, short, time, timeName) in [
            ("1.0\u{00A0}mi", "left", "30\u{00A0}min", "to go"),
            ("12.8\u{00A0}mi", "left", "6¾\u{00A0}h", "to go"),
            ("350\u{00A0}ft", "to the start", "5\u{00A0}min", "back"),
            ("0.9\u{00A0}mi", "to the parking", "50\u{00A0}min", "to go"),
            ("10.7\u{00A0}mi", "to the parking", "5½\u{00A0}h", "back"),
        ] {
            (words.number, words.short, words.time, words.timeName) = (number, short, time, timeName)
            // As it is while the way back wasn't asked for: without the time.
            words.note = short
            #expect(words.noteWithTime == "\(short), about \(time)")
            for size in [DynamicTypeSize.large, .xLarge, .accessibility1, .accessibility5] {
                for limits in [TextLimits.all[0], .smallest] {
                    let row = HikeWordsView(words: words, isInTwo: true, turn: 90, limits: limits)
                        .foregroundStyle(.white).environment(\.screen, screen).environment(\.dynamicTypeSize, size)
                        .frame(width: wide).frame(width: wide + 100)
                    let picture = try #require(ImageRenderer(content: row).cgImage)
                    #expect(isEmpty(picture, besides: 50), "\(number) \(short), \(time), \(size)")
                    // Large text has one number, and still says how long it takes.
                    guard size.isAccessibilitySize else { continue }
                    var inOne = words
                    (inOne.note, inOne.time) = ("\(short), about \(time)", nil)
                    let same = HikeWordsView(words: inOne, isInTwo: true, turn: 90, limits: limits)
                        .foregroundStyle(.white).environment(\.screen, screen).environment(\.dynamicTypeSize, size)
                        .frame(width: wide).frame(width: wide + 100)
                    let expected = try #require(ImageRenderer(content: same).cgImage)
                    #expect(
                        picture.dataProvider?.data == expected.dataProvider?.data,
                        "\(number) \(short) without \(time), \(size)")
                }
            }
        }
    }

    /// Neither a corner of the screen nor one of the ring cuts into the words at the bottom.
    @Test(arguments: Self.screens) func noCornerCutsIntoTheWords(screen: WatchScreen) async throws {
        var all: [HikeWords] = []
        try await walk("cedar-run-nature-trail") { guidance, text, closed in
            let words = HikeWords(text, guidance, self.estimate(guidance), closedIn: closed?.closedAhead)
            if !all.contains(where: { $0.title == words.title && ($0.note?.count ?? 0) == (words.note?.count ?? 0) }) {
                all.append(words)
            }
        }
        #expect(all.count > 4)
        let ground = MapGround(try await hikeInTheApp("cedar-run-nature-trail"))
        let whole = CGPath(
            roundedRect: CGRect(origin: .zero, size: screen.size), cornerWidth: screen.corner,
            cornerHeight: screen.corner, transform: nil)
        let ring = CGMutablePath()
        ring.addLines(between: screen.ring.points(from: 0, to: 1).map { CGPoint(x: $0.x, y: $0.y) })
        let band = ring.copy(
            strokingWithWidth: 2 * screen.inset + 1, lineCap: .butt, lineJoin: .round, miterLimit: 10)
        for isRinged in [false, true] {
            // What can't be seen of the two lower corners.
            let hidden = (Int(screen.height / 2)..<Int(screen.height)).flatMap { y in
                (0..<Int(screen.width)).filter { x in
                    let place = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                    return !whole.contains(place) || isRinged && (band.contains(place) || !ring.contains(place))
                }.map { (x: $0, y: y) }
            }
            #expect(hidden.count > 100)
            for words in all {
                for size in [DynamicTypeSize.large, .xLarge, .accessibility1, .accessibility5] {
                    let view = WordsAtTheBottom(
                        face: HikeFace(words: words, map: HikeMap(ground: ground)),
                        words: size.isAccessibilitySize ? words.stacked : words, isInTwo: !isRinged, hiker: 0.33,
                        isRinged: isRinged
                    )
                    .frame(width: screen.width, height: screen.height).foregroundStyle(.white)
                    .environment(\.screen, screen).environment(\.dynamicTypeSize, size)
                    let picture = try #require(ImageRenderer(content: view).cgImage)
                    let pixels = try #require(pixels(of: picture))
                    let cut = hidden.count { pixels[4 * ($0.y * picture.width + $0.x)] > 60 }
                    #expect(cut == 0, "\(words.note ?? "") \(size) \(isRinged)")
                }
            }
        }
    }

    private func pixels(of picture: CGImage) -> [UInt8]? {
        let (width, height) = (picture.width, picture.height)
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context == nil ? nil : pixels
    }

    /// Whether nothing is drawn in this many columns at either side of it.
    private func isEmpty(_ picture: CGImage, besides columns: Int) -> Bool {
        let (width, height) = (picture.width, picture.height)
        guard let pixels = pixels(of: picture) else { return false }
        return !(0..<height).contains { row in
            (0..<width).contains {
                // A letter may reach two points over its own edge, where nothing cuts it off.
                ($0 < columns - 2 || $0 > width - columns + 1) && pixels[4 * (row * width + $0) + 3] > 60
            }
        }
    }

    /// The word and the number of a warning are never smaller with large text than without it.
    @Test func largeTextMakesNoWarningSmaller() async throws {
        var all: [WristText] = []
        for id in ["high-country-pathway", "cedar-run-nature-trail"] {
            try await walk(id) { _, text, _ in
                if text.tone.isLoud, !all.contains(where: { $0.title == text.title && $0.note == text.note }) {
                    all.append(text)
                }
            }
        }
        #expect(all.count > 3)
        let screen = Self.small
        typealias Limits = FaceWords<Button<Text>>.Limits
        for text in all {
            func chosen(_ size: DynamicTypeSize) throws -> Limits {
                try Limits.all(at: size).first { limits in
                    let words = FaceWords(text: text, isDimmed: false, height: screen.height, limits: limits) {
                        Button("Way back") {}
                    }
                    .frame(width: 150).environment(\.dynamicTypeSize, size).environment(\.screen, screen)
                    let height = try #require(ImageRenderer(content: words).uiImage).size.height
                    return height <= screen.height - screen.clock.maxY - 2 - 12
                } ?? .least
            }
            let (usual, large) = (try chosen(.large), try chosen(.accessibility5))
            #expect(min(large.large, .accessibility5) >= min(usual.large, .large), "\(text.spoken)")
            #expect(min(large.small, .accessibility5) >= min(usual.small, .large), "\(text.spoken)")
        }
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
