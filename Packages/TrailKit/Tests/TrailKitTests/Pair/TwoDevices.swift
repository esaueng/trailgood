import Foundation
import WaterKit

@testable import TrailKit

/// An iPhone and a watch with one hiker, and a link between them that can lose, double and swap what is said. It stands in for the
/// apps, so that whole hikes can be tried in a moment.
final class TwoDevices {
    final class Device {
        let side: HikeSide
        var pair: HikePair
        /// What the app shows, as it has it from what it was told.
        var shown: HikeCopy?
        var isLocating = false
        var saved: [UUID: HikeCopy] = [:]
        var dropped: [UUID: HikeOutline] = [:]
        /// All that were ever let go here, by the hiker or for one that was under way already.
        var letGo: Set<UUID> = []
        var question: HikePair.LateEnd?
        var asksIfStillHiking = false
        var notes: [String] = []
        var way: HikeWord.Way?
        var around: Surroundings?
        /// What the trails of this device list as closed on the way, if they are newer than the hike.
        var newer: LaterClosures?
        /// What it has for the hike, on its disk, and how often it was told of any.
        var closures: LaterClosures?
        var learned = 0
        /// Where it is, apart from the hiker.
        var isLeftBehind = false
        var mayLocate = true
        var isOn = true
        /// No room left: nothing new can be saved.
        var isFull = false
        var paper: HikePaper?
        var sentBytes = 0
        var sentWords = 0

        init(_ side: HikeSide) { (self.side, pair) = (side, HikePair(side: side)) }

        var hike: HikeCopy? { shown }
        var isHiking: Bool { shown != nil }

        func start(_ hike: Hike, at now: Double, id: UUID = UUID()) throws {
            var recording = HikeRecording(id: id, hike: hike, startedAt: now, pace: .rule)
            recording.beginStretch(by: side, after: 0)
            paper = try HikePaper(.hike, HandedHike(hike, recording))
            shown = HikeCopy(recording, lines: [])
            isLocating = true
            pair.begin(shown!, papers: [paper!], at: now)
            look()
        }

        /// What the app does when a hike is open.
        private func look() {
            guard let shown else { return }
            for found in [closures, newer].compactMap(\.self) {
                if found.edition > closures?.edition ?? 0 { (closures, learned) = (found, learned + 1) }
                pair.know(found, of: shown.recording.id)
            }
        }

        func take(_ line: RawFormat.GPSLine) {
            guard isLocating, shown?.recording.takes(line.fix) == true else { return }
            shown?.lines.append(line)
            pair.add(line, to: shown!.recording.id)
        }

        func press(_ kind: HikeWord.Order.Kind, at now: Double) {
            guard shown != nil else { return }
            if pair.isFollowing {
                act(on: pair.say(kind, of: shown!.recording.id, at: now), at: now)
            } else {
                act(kind, at: now)
            }
        }

        private func act(_ kind: HikeWord.Order.Kind, at now: Double) {
            guard shown != nil else { return }
            switch kind {
            case .pause: shown!.recording.pause(at: now)
            case .goOn: shown!.recording.goOn(at: now)
            case .end: return end(at: now)
            case .drop:
                letGo.insert(shown!.recording.id)
                dropped[shown!.recording.id] = {
                    var outline = shown!.outline
                    outline.over = .init(at: now, distance: 0, isDropped: true)
                    return outline
                }()
                pair.drop(shown!.recording.id, at: now)
                return close()
            }
            pair.update(shown!.recording)
        }

        func end(at time: Double, isGuess: Bool = false) {
            if isFull { return }
            let distance = HikeStore.replay(shown!.lines.map(\.fix).filter { $0.t <= time }, of: shown!.recording)
                .distance
            shown!.recording.end(
                .init(at: time, distance: distance), fixes: shown!.lines.count, isGuess: isGuess)
            saved[shown!.recording.id] = shown
            pair.update(shown!.recording)
            close()
        }

        private func close() { (shown, isLocating, question) = (nil, false, nil) }

        func act(on steps: [HikePair.Step], at now: Double) {
            for step in steps {
                if case .follow(let copy, let handed) = step {
                    follow(copy, handed, at: now)
                    continue
                }
                if case .resume(let recording) = step {
                    resume(recording, at: now)
                    continue
                }
                // Every one is about the hike that is shown.
                guard step.hike == shown?.recording.id else {
                    notes.append("not this hike")
                    continue
                }
                switch step {
                case .append(let lines, let recording, _):
                    shown?.lines += lines
                    if recording.endedAt != nil, isFull {
                        shown?.recording = recording.goingOn(with: nil)
                        continue
                    }
                    shown?.recording = recording
                    if recording.endedAt != nil {
                        saved[recording.id] = shown
                        pair.update(recording)
                        close()
                    }
                case .takeOver(let recording):
                    shown?.recording = recording
                    isLocating = true
                    notes.append("took over")
                case .act(let kind, _): act(kind, at: now)
                case .lead(let way, _): self.way = way
                case .end(let at, let isGuess, _): end(at: at, isGuess: isGuess)
                case .drop:
                    notes.append("dropped")
                    close()
                case .ask(let end): question = end
                case .askIfStillHiking: asksIfStillHiking = true
                case .giveWay:
                    letGo.insert(step.hike)
                    notes.append("gave way")
                    close()
                case .close:
                    if let shown { saved[shown.recording.id] = shown }
                    close()
                case .around(let around, _): self.around = around
                case .learn(let found, _): (closures, learned) = (found, learned + 1)
                case .follow, .resume: break
                }
            }
        }

        private func follow(_ copy: HikeCopy, _ handed: HandedHike?, at now: Double) {
            let id = copy.recording.id
            if isFull || shown != nil && shown?.recording.id != id {
                return act(on: pair.couldNotTake(id, at: now), at: now)
            }
            if let handed { paper = try? HikePaper(.hike, handed) }
            if handed == nil, shown == nil, !copy.isOver { notes.append("nothing to show") }
            saved[id] = copy.isOver ? copy : nil
            dropped[id] = nil
            (shown, isLocating) = (copy.isOver ? nil : copy, false)
            asksIfStillHiking = false
            if copy.isOver { question = nil }
            pair.hasTaken(id, at: now)
            look()
        }

        /// The app is closed, and what isn't on the disk is gone.
        func quit() { (isOn, pair) = (false, HikePair(side: side)) }

        func open(at now: Double) {
            isOn = true
            guard let shown else { return }
            resume(shown.recording, at: now)
        }

        private func resume(_ recording: HikeRecording, at now: Double) {
            guard var copy = shown ?? saved[recording.id] else { return }
            if copy.recording.writer == side {
                copy.recording.beginStretch(by: side, after: copy.lines.count)
                isLocating = true
            }
            shown = copy
            pair.begin(copy, papers: [paper].compactMap(\.self), at: now)
            look()
        }

        func known(_ id: UUID) -> HikePair.Known? {
            dropped[id].map { .dropped($0) } ?? saved[id].map { .copy($0, paper) }
        }
    }

    let phone = Device(.phone)
    let watch = Device(.watch)
    private(set) var now = 1_000_000.0
    /// The hiker, m east of the start.
    private(set) var east = 0.0
    var speed = 1.2
    var isConnected = true
    /// How often a word is lost, comes twice or comes late.
    var trouble = 0.0
    private var onTheWay: [(at: Double, to: HikeSide, data: Data)] = []
    private var random: SplitMix

    init(seed: UInt64 = 1) { random = SplitMix(state: seed) }

    subscript(side: HikeSide) -> Device { side == .phone ? phone : watch }

    func chance(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &random) < share }
    func pick(_ range: Range<Int>) -> Int { Int.random(in: range, using: &random) }

    func run(_ seconds: Int) {
        for _ in 0..<seconds {
            now += 1
            east += speed
            for device in [phone, watch] where device.isOn {
                // Two devices never measure the same.
                let place = at(device.isLeftBehind ? 0 : east + (device.side == .phone ? 0.5 : 0), 0)
                device.take(
                    RawFormat.GPSLine(
                        ts: now + (device.side == .phone ? 0.25 : 0), lat: place.latitude, lon: place.longitude,
                        alt: nil,
                        hacc: 5, vacc: nil, spd: device.isLeftBehind ? 0 : speed, spdacc: nil, crs: nil, crsacc: nil))
                device.pair.live = .init(asOf: now)
                device.act(on: device.pair.tick(at: now, mayLocate: device.mayLocate), at: now)
            }
            talk()
        }
    }

    /// Whatever can be said within this second.
    private func talk() {
        for _ in 0..<12 {
            for device in [phone, watch] where device.isOn && isConnected {
                guard let word = device.pair.speak(at: now), let data = try? word.encoded() else { continue }
                device.sentBytes += data.count
                device.sentWords += 1
                if chance(trouble) { continue }
                let late = chance(trouble) ? Double(pick(1..<8)) : 0
                onTheWay.append((now + late, device.side.other, data))
                if chance(trouble) { onTheWay.append((now + Double(pick(0..<20)), device.side.other, data)) }
            }
            let due = onTheWay.filter { $0.at <= now }
            onTheWay.removeAll { $0.at <= now }
            for (_, side, data) in due where self[side].isOn {
                let device = self[side]
                guard let word = try? HikeWord(encoded: data) else { continue }
                device.act(on: device.pair.hear(word, at: now, known: device.known), at: now)
            }
            if due.isEmpty { break }
        }
    }

    /// Both have the same hike, fix by fix.
    var areSame: Bool { Self.areSame(phone.shown, watch.shown) }

    /// What the iPhone has once the file of the hike has come from the watch.
    func bringFile(of id: UUID) {
        guard let file = watch.saved[id] else { return }
        guard let mine = phone.saved[id] else { return phone.saved[id] = file }
        if mine.isReplaced(by: file, from: .watch) { phone.saved[id] = file }
    }

    static func areSame(_ a: HikeCopy?, _ b: HikeCopy?) -> Bool {
        guard let a, let b else { return false }
        return a.outline == b.outline && a.lines.map(\.ts) == b.lines.map(\.ts)
    }

    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
