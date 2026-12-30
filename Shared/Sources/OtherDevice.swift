#if DEBUG
    import Foundation
    import TrailKit
    import WaterKit

    /// A stand-in for the other device and the link to it, for tests: a simulator has none, and a real one can't be made to lose
    /// contact on time. It takes part in a hike just as the other app does, only without a screen.
    @MainActor
    final class OtherDevice: HikeWire {
        private(set) var pair = HikePair(side: ThisDevice.side.other)
        private(set) var hike: HikeCopy?
        private(set) var saved: [HikeCopy] = []
        private(set) var isRecording = false
        private(set) var question: HikePair.LateEnd?
        private(set) var wakes = 0
        /// What it was told of closures that the hike didn't begin with.
        private(set) var closures: LaterClosures?
        /// The words that came from the app.
        private(set) var heard = 0
        /// An older app doesn't know any of this.
        var isOld = false
        var isReady = true
        var isReachable = true
        /// What becomes of each word that this device says: usually it arrives once.
        var link: (Data) -> [Data] = { [$0] }
        /// The app under test.
        var app: ((Data) async -> Void)?
        let now: () -> Double

        init(now: @escaping () -> Double = { Date.now.timeIntervalSince1970 }) { self.now = now }

        // MARK: The link

        private var waiting: [Data] = []

        func send(_ word: Data) {
            guard isReachable, !isOld else { return }
            waiting.append(word)
        }

        func wake() { wakes += 1 }

        /// Both say all they have to say.
        func talk() async {
            if isOld { waiting = [] }
            for _ in 0..<20 {
                let words = waiting
                waiting = []
                for data in words {
                    heard += 1
                    guard let word = try? HikeWord(encoded: data) else { continue }
                    act(on: pair.hear(word, at: now()))
                }
                guard isReachable, !isOld, let app, let word = pair.speak(at: now()), let data = try? word.encoded()
                else {
                    if words.isEmpty, waiting.isEmpty { return }
                    continue
                }
                for data in link(data) { await app(data) }
            }
        }

        /// A second has passed.
        func tick() async {
            pair.live = .init(asOf: now())
            act(on: pair.tick(at: now(), mayLocate: true))
            await talk()
        }

        // MARK: The hiker there

        func start(_ hike: Hike, edition: Int? = nil) throws {
            var recording = HikeRecording(hike: hike, startedAt: now(), edition: edition, pace: .rule)
            recording.beginStretch(by: pair.side, after: 0)
            let copy = HikeCopy(recording, lines: [])
            (self.hike, isRecording) = (copy, true)
            pair.begin(copy, papers: [try HikePaper(.hike, HandedHike(hike, recording))], at: now())
        }

        func take(_ line: RawFormat.GPSLine) {
            guard isRecording, let old = hike, old.recording.takes(line.fix) else { return }
            hike = HikeCopy(old.recording, lines: old.lines + [line])
            pair.add(line, to: old.recording.id)
        }

        func press(_ kind: HikeWord.Order.Kind) {
            guard let id = hike?.recording.id else { return }
            if pair.isFollowing { act(on: pair.say(kind, of: id, at: now())) } else { act(kind) }
        }

        func tell(_ what: String, at time: Double) {
            if let id = hike?.recording.id { pair.tell(what, at: time, of: id) }
        }
        /// The trails there are newer than the hike, and list this.
        func know(_ closures: LaterClosures) {
            if let id = hike?.recording.id { pair.know(closures, of: id) }
        }
        func lead(back: Bool) {
            if let id = hike?.recording.id { pair.lead(.init(wantsWayBack: back, walksOn: false, at: now()), of: id) }
        }
        func keep() {
            if let id = hike?.recording.id { (question, _) = (nil, pair.keep(id)) }
        }
        func has(workout: Bool) { pair.hasWorkout = workout }
        func look(_ isLooking: Bool) { pair.isWatched = isLooking }
        func measure(_ heart: HeartRate) {
            if let id = hike?.recording.id { pair.measure(heart, of: id) }
        }

        /// The app is closed there, and opened again.
        func restart() {
            pair = HikePair(side: pair.side)
            guard var hike else { return }
            if hike.recording.writer == pair.side {
                hike.recording.beginStretch(by: pair.side, after: hike.lines.count)
            }
            self.hike = hike
            pair.begin(hike, papers: [], at: now())
        }

        private func act(_ kind: HikeWord.Order.Kind) {
            guard var hike else { return }
            switch kind {
            case .pause: hike.recording.pause(at: now())
            case .goOn: hike.recording.goOn(at: now())
            case .end: return end(at: now())
            case .drop:
                (self.hike, isRecording) = (nil, false)
                return pair.drop(hike.recording.id, at: now())
            }
            self.hike = hike
            pair.update(hike.recording)
        }

        private func end(at time: Double, isGuess: Bool = false) {
            guard var hike else { return }
            hike.recording.end(hike.end(at: time), fixes: hike.lines.count, isGuess: isGuess)
            saved.append(hike)
            (self.hike, isRecording) = (nil, false)
            pair.update(hike.recording)
        }

        private func act(on steps: [HikePair.Step]) {
            for step in steps {
                switch step {
                case .follow(let copy, _):
                    show(copy)
                    pair.hasTaken(copy.recording.id, at: now())
                case .append(let lines, let recording, _):
                    if let hike { show(HikeCopy(recording, lines: hike.lines + lines)) }
                    if recording.endedAt != nil { pair.update(recording) }
                case .takeOver(let recording):
                    if let hike { (self.hike, isRecording) = (HikeCopy(recording, lines: hike.lines), true) }
                case .act(let kind, _): act(kind)
                case .end(let time, let isGuess, _): end(at: time, isGuess: isGuess)
                case .drop, .giveWay, .close: (hike, isRecording) = (nil, false)
                case .ask(let end): question = end
                case .learn(let found, _): closures = found
                case .lead, .askIfStillHiking, .resume, .around: break
                }
            }
        }

        private func show(_ copy: HikeCopy) {
            isRecording = false
            if copy.recording.endedAt == nil { return hike = copy }
            hike = nil
            saved.append(copy)
        }

        // MARK: In the app, for UI tests

        /// `-otherDevice begins` for one that starts a hike shortly after the app has opened, and `-otherDevice follows` for one that
        /// takes part in a hike that is started here. With `-otherWaits 20` it only starts so many seconds later. With `-otherLeaves 20` it is gone so many seconds after that.
        /// With `-otherEnds 90` the hike is ended there so long after it left, and it is back a minute later. With `-otherHeart 128` it
        /// is a watch that measures about that, for the first `-otherHeartFor 60` seconds if that is given. With `-otherIsOlder YES` it has
        /// older trails, in which nothing was closed on that one, and with `-otherWalks "45.1,-84.3 45.2,-84.3"` it goes that way.
        static let inTheApp: OtherDevice? = {
            guard let role = UserDefaults.standard.string(forKey: "otherDevice") else { return nil }
            let device = OtherDevice()
            device.play(begins: role == "begins")
            return device
        }()

        /// The trail to walk there. Set by the app once its trails are open.
        var trail: Hike?

        private func play(begins: Bool) {
            Task {
                var (step, line): (Int, [Coordinate]) = (0, [])
                var waits = UserDefaults.standard.integer(forKey: "otherWaits")
                while true {
                    try? await Task.sleep(for: .seconds(1))
                    if app == nil { continue }
                    if begins, step == 0, waits > 0 {
                        waits -= 1
                        continue
                    }
                    if begins, step == 0 {
                        guard var trail else { continue }
                        let isOlder = UserDefaults.standard.bool(forKey: "otherIsOlder")
                        if isOlder {
                            trail.sections = []
                            (trail.access.status, trail.access.reasons) = (.noClosureListed, [])
                        }
                        guard (try? start(trail, edition: isOlder ? 0 : nil)) != nil else { continue }
                        line = Self.places("otherWalks") ?? trail.lines.first ?? []
                    }
                    if hike != nil || step > 0 { step += 1 }
                    let leaves = UserDefaults.standard.double(forKey: "otherLeaves")
                    let ends = UserDefaults.standard.double(forKey: "otherEnds")
                    if leaves > 0, step > Int(leaves) {
                        if ends > 0, step == Int(leaves + ends) { press(.end) }
                        isReachable = ends > 0 && step > Int(leaves + ends) + 60
                    }
                    if isReachable, begins, let place = Self.place(on: line, after: Double(step) * 1.4) {
                        take(
                            RawFormat.GPSLine(
                                ts: now(), lat: place.latitude, lon: place.longitude, alt: nil, hacc: 5, vacc: nil,
                                spd: 1.4, spdacc: nil, crs: nil, crsacc: nil))
                    }
                    let (beats, long) = (
                        UserDefaults.standard.double(forKey: "otherHeart"),
                        UserDefaults.standard.double(forKey: "otherHeartFor")
                    )
                    if beats > 0, step.isMultiple(of: 5), long == 0 || step <= Int(long) {
                        measure(HeartRate(beats: beats, at: now()))
                    }
                    if isReachable { await tick() }
                }
            }
        }

        private static func places(_ key: String) -> [Coordinate]? {
            UserDefaults.standard.string(forKey: key)?.split(separator: " ").compactMap {
                let numbers = $0.split(separator: ",").compactMap { Double($0) }
                return numbers.count == 2 ? Coordinate(latitude: numbers[0], longitude: numbers[1]) : nil
            }
        }

        static func place(on line: [Coordinate], after distance: Double) -> Coordinate? {
            var left = distance
            for (a, b) in zip(line, line.dropFirst()) {
                let length = a.distance(to: b)
                if left <= length, length > 0 {
                    let share = left / length
                    return Coordinate(
                        latitude: a.latitude + share * (b.latitude - a.latitude),
                        longitude: a.longitude + share * (b.longitude - a.longitude))
                }
                left -= length
            }
            return line.last
        }
    }
#endif
