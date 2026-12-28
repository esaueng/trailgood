import Foundation
import Observation
import TrailKit
import WaterKit

/// The way to the other device: WatchConnectivity, or a stand-in for tests.
@MainActor
protocol HikeWire: AnyObject {
    /// Something that is sent now arrives, as far as anyone knows.
    var isReachable: Bool { get }
    func send(_ word: Data)
    /// Opens the app there, if this device can do that.
    func wake()
}

/// What the app does when a hike is on both devices.
@MainActor
protocol HikeHost: AnyObject {
    var session: HikeSession? { get }
    var store: HikeStore { get }
    /// The app may begin to use GPS now.
    var mayLocate: Bool { get }
    /// Shows a hike that the other device records, with everything that comes with a hike.
    func follow(_ copy: HikeCopy, on handed: HandedHike) async
    /// The hiker did this, here or on the other device.
    func perform(_ kind: HikeWord.Order.Kind)
    /// It was over at that time.
    func end(at end: HikeTracker.End, fixes: Int)
    /// It has ended on the other device, and is saved here.
    func hasEnded()
    /// It isn't kept, or can't be shown any more.
    func leave(isDeleted: Bool)
    /// A break has begun or ended.
    func hasChanged()
    func goOn(with recording: HikeRecording) async
    func askIfStillHiking()
    func say(_ text: String)
    /// Gives a warning here. False when it can't reach the hiker.
    func announce(_ warning: Warning) -> Bool
    /// The other device was just heard. Nil when it doesn't matter any more.
    func heard(from hike: HikeSession?)
}

/// Keeps a hike the same on the iPhone and the watch. What to say and to do is up to `HikePair`. This gives it the time and the
/// link, and does what it says, one after the other.
@MainActor @Observable
final class HikeCompanion: HikePartner {
    private var pair: HikePair
    @ObservationIgnored private weak var host: (any HikeHost)?
    private let wire: any HikeWire
    private let now: () -> Double
    @ObservationIgnored private var ticks: Task<Void, Never>?
    /// The steps that are still being done.
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var workID = 0
    @ObservationIgnored private var isSeen = false
    /// Since then this device records what the other one began.
    private var hasTakenOver = false
    /// How it is with the device that records, by its last word.
    private var live: HikeWord.Live?

    /// The hike was ended on the other device, but the hiker has walked on. Until they say.
    var lateEnd: HikePair.LateEnd?

    init(wire: any HikeWire, now: @escaping () -> Double = { Date.now.timeIntervalSince1970 }) {
        (self.wire, self.now) = (wire, now)
        pair = HikePair(side: ThisDevice.side)
    }

    /// Once the trails are open and a hike that was cut off goes on. Before that nobody could answer.
    func begin(for host: any HikeHost) {
        self.host = host
        #if DEBUG
            (wire as? OtherDevice)?.app = { [weak self] in await self?.hear($0) }
        #endif
        if let session = host.session { join(session) }
        talk(isAsking: true)
    }

    // MARK: What the hiker sees

    /// Where the hike is recorded, and whether there is contact. Nil on the device that records it, as long as all is well.
    var line: String? {
        let (here, there) = (ThisDevice.name, ThisDevice.other)
        if let lost = pair.lostSince, pair.isFollowing || hasTakenOver {
            let time = Date(timeIntervalSince1970: lost).formatted(date: .omitted, time: .shortened)
            let since = "No contact with your \(there) since \(time)."
            return pair.isFollowing ? since : "\(since) Your \(here) records now."
        }
        if pair.isFollowing {
            if live?.isBlind == true { return "Your \(there) can’t use your location. Look at it there." }
            if live?.isNotSaving == true { return "Your \(there) can’t save the hike. Free some space there." }
            return "Recorded on your \(there)"
        }
        return pair.elsewhere.map { "Another hike is under way on your \(there): \($0)" }
    }

    /// The line is about something to look at.
    var isLineImportant: Bool { line != nil && line != "Recorded on your \(ThisDevice.other)" }

    /// What the hiker has just done is still on its way.
    var isWaiting: Bool { pair.isWaiting }

    /// The other device keeps this hike as a workout.
    var otherHasWorkout: Bool { pair.otherHasWorkout }

    /// This device keeps the hike as a workout. Only for the watch.
    func has(workout: Bool) {
        guard pair.hasWorkout != workout else { return }
        pair.hasWorkout = workout
        talk()
    }

    // MARK: What the app says

    /// A hike has started or gone on here.
    func began(_ session: HikeSession) {
        join(session)
        wire.wake()
        talk()
    }

    private func join(_ session: HikeSession) {
        guard session.partner == nil else { return }
        session.partner = self
        (hasTakenOver, live, lateEnd) = (false, nil, nil)
        pair.begin(session.takeOpened(), papers: [session.paper].compactMap(\.self), at: now())
        pair.live = session.live
        keepTime()
    }

    /// The hiker didn't want to keep it.
    func dropped() {
        lateEnd = nil
        pair.drop(at: now())
        talk()
        keepTime()
    }

    /// Whether the hiker goes on, though the hike was ended on the other device.
    func answer(keeps: Bool) {
        guard lateEnd != nil else { return }
        lateEnd = nil
        if keeps { pair.keep() } else { host?.perform(.end) }
        talk()
    }

    /// The hiker is still hiking, after a long time without contact.
    func goOnAlone() {
        run(pair.takeOverNow(at: now()))
        talk()
    }

    // MARK: HikePartner

    func recorded(_ line: RawFormat.GPSLine) { pair.add(line) }

    func changed(_ recording: HikeRecording) {
        pair.update(recording)
        if recording.endedAt != nil { lateEnd = nil }
        talk()
        keepTime()
    }

    func ask(for kind: HikeWord.Order.Kind) {
        run(pair.say(kind, at: now()))
        talk()
        keepTime()
    }

    func lead(_ way: HikeWord.Way) {
        pair.lead(way)
        talk()
    }

    func isWatched(_ isWatched: Bool) {
        isSeen = isWatched
        pair.isWatched = isWatched
        // Nothing on the screen may be from before.
        talk(isAsking: isWatched && pair.isFollowing)
        keepTime()
    }

    func found(_ around: Surroundings) {
        guard !pair.isFollowing else { return }
        Task {
            guard let paper = await Self.paper(around) else { return }
            pair.add(paper)
            talk()
        }
    }

    @concurrent
    private static func paper(_ around: Surroundings) async -> HikePaper? { try? HikePaper(.around, around) }

    /// How long the iPhone waits for the watch to give the same warning, s.
    private static let warnsAfter = 5.0

    /// The wrist is the better place. So the iPhone stays quiet once the watch has said that it gave the same warning, and only
    /// then: rather two than none.
    func tell(_ warning: Warning, what: String, at time: Double) {
        guard let host else { return }
        if ThisDevice.side == .phone, pair.hasHeard, !pair.isLost, wire.isReachable, !isSeen {
            // The watch finds the same in the same places, so it has to have them.
            pair.hurry()
            talk()
            let limit = now() + Self.warnsAfter
            Task { [weak self] in
                while let self, now() < limit {
                    if pair.hasTold(what, at: time) { return }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                _ = self?.host?.announce(warning)
            }
        } else if host.announce(warning) {
            pair.tell(what, at: time)
            talk()
        }
    }

    // MARK: The link

    /// The other device can be reached, or can't any more.
    func reachabilityChanged() {
        guard wire.isReachable, let host else { return }
        talk(isAsking: host.session != nil || !pair.hasHeard)
        keepTime()
    }

    /// The file of a hike that has ended on the watch, while it still goes on here.
    func hear(_ parcel: HikeParcel) async {
        run(pair.hear(parcel, at: now()))
        await work?.value
    }

    /// Asks the other device what it has, as when the app was opened for that.
    func hello() { talk(isAsking: true) }

    /// Returns once all that follows from it is done.
    func hear(_ data: Data) async {
        // One from a newer app that can't be read, like one from an older one that says nothing, changes nothing here.
        guard let host, let word = try? HikeWord(encoded: data) else { return }
        let store = host.store
        run(pair.hear(word, at: now(), known: store.known))
        host.heard(from: host.session)
        talk()
        keepTime()
        await work?.value
    }

    private func talk(isAsking: Bool = false) {
        guard host != nil, wire.isReachable else { return }
        if let session = host?.session, !session.isFollowing { pair.live = session.live }
        guard let word = pair.speak(at: now(), isAsking: isAsking) else { return }
        if let session = host?.session, !session.isFollowing { session.keepAll() }
        if let data = try? word.encoded() { wire.send(data) }
    }

    // MARK: Time

    /// Only while there is something to wait for.
    private func keepTime() {
        guard ticks == nil, mustKeepTime else { return }
        ticks = Task { [weak self] in
            while !Task.isCancelled {
                // A phone or watch that nobody looks at has time.
                let wait = self.map { $0.isSeen || $0.pair.isInAHurry ? 1.0 : 3.0 } ?? 1
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait / 4))
                guard let self, !Task.isCancelled else { return }
                tick()
                if !mustKeepTime {
                    ticks = nil
                    return
                }
            }
        }
    }

    private var mustKeepTime: Bool { pair.isBusy && (host?.session?.isEnded == false || wire.isReachable) }

    func tick() {
        guard let host else { return }
        // What is still being done comes first.
        if work == nil { run(pair.tick(at: now(), mayLocate: host.mayLocate)) }
        talk()
    }

    // MARK: Steps

    private func run(_ steps: [HikePair.Step]) {
        guard !steps.isEmpty else { return }
        let before = work
        workID += 1
        let id = workID
        // Most of them take no time, and then nothing has to wait.
        if before == nil, steps.allSatisfy(\.isShort) {
            for step in steps { doNow(step) }
            return
        }
        work = Task { [weak self] in
            await before?.value
            for step in steps { await self?.perform(step) }
            if let self, workID == id { work = nil }
        }
    }

    private func perform(_ step: HikePair.Step) async {
        switch step {
        case .follow(let copy, let handed): await follow(copy, handed)
        case .resume(let recording): await host?.goOn(with: recording)
        default: doNow(step)
        }
    }

    private func follow(_ copy: HikeCopy, _ handed: HandedHike?) async {
        guard let host else { return }
        (hasTakenOver, lateEnd) = (false, nil)
        if let session = host.session, session.id == copy.recording.id {
            do {
                try await session.take(copy)
            } catch {
                return host.say("Couldn’t save the hike from your \(ThisDevice.other). \(error.localizedDescription)")
            }
            return session.isEnded ? host.hasEnded() : host.hasChanged()
        }
        guard host.session == nil, let handed else { return }
        await host.follow(copy, on: handed)
        guard let session = host.session, session.id == copy.recording.id else { return pair.forget() }
        // The pair has all of it already.
        _ = session.takeOpened()
        session.partner = self
        session.isPartnerNew()
        keepTime()
    }

    private func doNow(_ step: HikePair.Step) {
        guard let host else { return }
        switch step {
        case .append(let lines, let recording, let live):
            guard let session = host.session, session.id == recording.id else { return }
            if let live { self.live = live }
            session.append(lines, recording, live)
            if session.isEnded { host.hasEnded() } else { host.hasChanged() }
        case .takeOver(let recording):
            hasTakenOver = true
            host.session?.takeOver(recording)
            host.hasChanged()
        case .act(let kind): host.perform(kind)
        case .lead(let way): host.session?.lead(way)
        case .end(let time): if let mine = pair.mine { host.end(at: mine.end(at: time), fixes: mine.lines.count) }
        case .drop: host.leave(isDeleted: true)
        case .ask(let end): lateEnd = end
        case .askIfStillHiking: host.askIfStillHiking()
        case .giveWay:
            host.leave(isDeleted: true)
            host.say("A hike is already under way on your \(ThisDevice.other). Here it is.")
        case .close: host.leave(isDeleted: false)
        case .around(let around): host.session?.add(around)
        case .follow, .resume: break
        }
    }
}

extension HikePair.Step {
    fileprivate var isShort: Bool {
        switch self {
        case .follow, .resume: false
        default: true
        }
    }
}
