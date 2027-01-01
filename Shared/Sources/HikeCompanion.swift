import Foundation
import Observation
import TrailKit
import WaterKit

/// The way to the other device: WatchConnectivity, or a stand-in for tests.
@MainActor
protocol HikeWire: AnyObject {
    /// The system has the link ready. Before that nobody knows if the other device can be reached.
    var isReady: Bool { get }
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
    /// The trails on this device. Nil while they aren't open.
    var trails: Edition? { get }
    /// Shows a hike that the other device records, with everything that comes with a hike. In place of one that is over, when that is
    /// still on the screen. Throws when it isn't on the disk here.
    func follow(_ copy: HikeCopy, on handed: HandedHike) async throws
    /// The hiker did this, here or on the other device.
    func perform(_ kind: HikeWord.Order.Kind)
    /// It was over at that time.
    func end(at end: HikeTracker.End, fixes: Int, isGuess: Bool)
    /// It has ended on the other device, and is saved here.
    func hasEnded()
    /// It isn't kept, or can't be shown any more.
    func leave(isDeleted: Bool)
    /// A break has begun or ended.
    func hasChanged()
    func goOn(with recording: HikeRecording) async
    func askIfStillHiking()
    func say(_ text: String)
    /// Gives a warning here.
    /// - Parameter given: Called once the hiker has really got it, and never when it can't reach them.
    func announce(_ warning: Warning, given: @escaping @MainActor () -> Void)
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
    /// The hike that couldn't be taken over, and that the hiker knows of.
    @ObservationIgnored private var failed: HikeRecording.ID?
    /// Since then this device records what the other one began.
    private var hasTakenOver = false
    /// How it is with the device that records, by its last word.
    private var live: HikeWord.Live?
    /// What the other device has told of this hike, by its last word.
    @ObservationIgnored private var toldThere: [HikeWord.Told] = []
    /// Goes up each time the contact is lost or back.
    @ObservationIgnored private(set) var contact = 0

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
    func otherHasWorkout(of hike: HikeRecording.ID) -> Bool { pair.otherHasWorkout(of: hike) }

    /// This device keeps the hike as a workout. Only for the watch.
    func has(workout: Bool) {
        guard pair.hasWorkout != workout else { return }
        pair.hasWorkout = workout
        talk()
    }

    /// The heart rate during this hike as the watch has last measured it, for the iPhone. Nil until the first,
    /// and on the iPhone while nobody looks at the hike.
    var heart: HeartRate? { pair.heart }
    /// There was one during this hike.
    var hasHeart: Bool { pair.hasHeart }

    /// The watch has measured the heart rate. It goes to the iPhone only while somebody looks at the hike there.
    /// - Parameter hike: The one whose workout has measured it. That can still be the last one, when the next has begun.
    func measured(_ heart: HeartRate, of hike: HikeRecording.ID) {
        guard let session = host?.session, session.id == hike, !session.isEnded else { return }
        pair.measure(heart, of: hike)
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
        // It can be on the screen since before, and the one until now isn't any more.
        isSeen = session.isWatched && !session.isEnded
        pair.isWatched = isSeen
        lookForClosures(on: session)
        keepTime()
    }

    /// The hike can have begun with older trails than those here. What these list as closed on its way both devices have to know.
    private func lookForClosures(on session: HikeSession) {
        if let known = session.closures { pair.know(known, of: session.id) }
        guard let edition = host?.trails, !session.isEnded else { return }
        Task { [weak self] in
            guard let found = await session.laterClosures(in: edition), let self, !session.isEnded else { return }
            pair.know(found, of: session.id)
            run([.learn(found, session.id)])
            talk()
        }
    }

    /// The hiker didn't want to keep it.
    func dropped(_ hike: HikeRecording.ID) {
        lateEnd = nil
        pair.drop(hike, at: now())
        talk()
        keepTime()
    }

    /// Whether the hiker goes on, though the hike was ended on the other device.
    func answer(keeps: Bool) {
        guard let end = lateEnd else { return }
        lateEnd = nil
        guard end.hike == host?.session?.id else { return }
        if keeps { pair.keep(end.hike) } else { host?.perform(.end) }
        talk()
    }

    /// The hiker is still hiking, after a long time without contact.
    func goOnAlone() {
        run(pair.takeOverNow(at: now()))
        talk()
    }

    // MARK: HikePartner

    func recorded(_ line: RawFormat.GPSLine, on hike: UUID) { pair.add(line, to: hike) }

    func changed(_ recording: HikeRecording) {
        pair.update(recording)
        if recording.endedAt != nil { lateEnd = nil }
        talk()
        keepTime()
    }

    func ask(for kind: HikeWord.Order.Kind) {
        guard let hike = host?.session?.id else { return }
        run(pair.say(kind, of: hike, at: now()))
        talk()
        keepTime()
    }

    func lead(_ way: HikeWord.Way) {
        guard let hike = host?.session?.id else { return }
        pair.lead(way, of: hike)
        talk()
    }

    func isWatched(_ isWatched: Bool, _ hike: UUID) {
        // The page of an old hike can go away after that of the new one has come.
        if let open = host?.session?.id, open != hike { return }
        isSeen = isWatched
        pair.isWatched = isWatched
        // Nothing on the screen may be from before.
        talk(isAsking: isWatched && pair.isFollowing)
        keepTime()
    }

    func found(_ around: Surroundings) {
        guard !pair.isFollowing, let hike = host?.session?.id else { return }
        Task {
            guard let paper = await Self.paper(around) else { return }
            pair.add(paper, to: hike)
            talk()
        }
    }

    @concurrent
    private static func paper(_ around: Surroundings) async -> HikePaper? { try? HikePaper(.around, around) }

    /// How long the iPhone waits for the watch to give the same warning, s.
    private static let warnsAfter = 5.0
    /// Both find something about the trail at the same fix, or nearly. What comes later each looks for in its own time, s.
    private static let sameTime = (event: 10.0, caution: 60.0, turn: 15.0)

    /// The wrist is the better place. So the iPhone stays quiet once the watch has said that the hiker got the same warning there, and
    /// only then: rather two than none. Somebody who looks at the iPhone gets a warning there at once. A turn is on its screen anyway,
    /// so only one of the two tells it, also then.
    func tell(_ warning: Warning, what: String, at time: Double) {
        guard let host, let hike = host.session?.id else { return }
        if ThisDevice.side == .phone, pair.hasHeard, !pair.isLost, wire.isReachable, !isSeen || warning.isTurn {
            // The watch may not tell a turn right before or after it, and has to know that in time.
            if !warning.isTurn { pair.tell(what, at: time, of: hike) }
            // The watch finds the same in the same places, so it has to have them.
            pair.hurry()
            talk()
            let limit = now() + Self.warnsAfter
            let margin =
                warning.isTurn
                ? Self.sameTime.turn : warning.caution == nil ? Self.sameTime.event : Self.sameTime.caution
            Task { [weak self] in
                while let self, now() < limit {
                    if pair.hasTold(what, at: time, within: margin) { return }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                // It can have said so since the last look.
                if self?.pair.hasTold(what, at: time, within: margin) != false { return }
                guard let host = self?.host, let session = host.session, session.id == hike else { return }
                if warning.isTurn {
                    // What was told meanwhile goes before a turn, and the hiker may have taken it.
                    guard session.isTurnAwaited else { return session.turnWasNotTold() }
                } else {
                    session.isWarned()
                }
                host.announce(warning) {}
            }
        } else {
            host.announce(warning) { [weak self] in
                self?.pair.tell(what, at: time, of: hike)
                self?.talk()
            }
        }
    }

    /// A warning of the other device counts here too: no turn comes right after it. The iPhone says that it warns when it begins to wait
    /// for the watch.
    private func noteWarnings() {
        let told = pair.toldThere
        defer { toldThere = told }
        let isNew = told.contains {
            !$0.isTurn && !toldThere.contains($0) && now() - $0.at <= Self.newFor
        }
        if isNew { host?.session?.isWarned(after: ThisDevice.side == .watch ? Self.warnsAfter : 0) }
    }
    /// One from longer ago, s, only comes now because there was no contact.
    private static let newFor = 60.0

    // MARK: The link

    /// The other device can be reached, or can't any more.
    func reachabilityChanged() {
        contact += 1
        pair.contactChanged()
        guard wire.isReachable, let host else { return }
        talk(isAsking: host.session != nil || !pair.hasHeard)
        keepTime()
    }

    /// The file of a hike that has ended on the watch, while it still goes on here.
    /// - Returns: False when that hike isn't the one that is open, whatever is. Then nobody here is walking it, and the file can finish it.
    func hear(_ parcel: HikeParcel) async -> Bool {
        guard host?.session?.id == parcel.recording.id else { return false }
        run(pair.hear(parcel, at: now()))
        await work?.value
        return true
    }

    /// Asks the other device what it has, as when the app was opened for that.
    func hello() { talk(isAsking: true) }

    /// How long the Action button waits for each of these. An app that has just been opened there needs a few seconds.
    private static let waits = (link: 8.0, reach: 1.0, answer: 8.0, hike: 8.0)

    /// Asks the other device whether a hike is under way there, and waits until that is here.
    /// - Returns: Whether one can start here: the other device has just said that it has none, or it can't be reached. False when it
    ///   doesn't answer, as one with an older app.
    func isFreeToStart(until end: ContinuousClock.Instant) async -> Bool {
        // The app can have been opened a moment ago. Until the link is there nobody knows if the other device can be reached. On a
        // watch without an iPhone it never comes, and the system doesn't say so.
        await wait(Self.waits.link, until: end) { wire.isReady }
        // The system says that a little later.
        if wire.isReady { await wait(Self.waits.reach, until: end) { wire.isReachable } }
        guard wire.isReachable else { return !isComing }

        let question = pair.ask()
        var asked = -Double.infinity
        let start = ContinuousClock.now
        await wait(Self.waits.answer, until: end) {
            if pair.isAnswered(question) { return true }
            // An app that was still opening there has missed it.
            let passed = (ContinuousClock.now - start) / .seconds(1)
            if passed - asked >= 1 {
                asked = passed
                talk(isAsking: true)
            }
            return false
        }
        guard pair.isAnswered(question) else { return !wire.isReachable && !isComing }
        await wait(Self.waits.hike, until: end) { !isComing }
        return !isComing && !pair.hasHikeThere
    }

    private var isComing: Bool { pair.isUnderWay || work != nil }

    /// Whether a hike is under way on the other device, or on its way from there, by what is known here now.
    var knowsOfOneThere: Bool { isComing || wire.isReachable && pair.hasHikeThere }

    private func wait(_ seconds: Double, until end: ContinuousClock.Instant, _ isDone: () -> Bool) async {
        let end = min(end, .now + .seconds(seconds))
        while !isDone(), .now < end {
            // Once it is cancelled it doesn't wait any more.
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
    }

    /// Returns once all that follows from it is done.
    /// - Parameter arrived: `contact` when it came, if it had to wait since, as while the app was opening.
    func hear(_ data: Data, arrived: Int? = nil) async {
        // One from a newer app that can't be read, like one from an older one that says nothing, changes nothing here.
        guard let host, let word = try? HikeWord(encoded: data) else { return }
        let store = host.store
        let steps = pair.hear(word, at: now(), isLate: arrived.map { $0 != contact } ?? false, known: store.known)
        // Before the fixes that came with it, as one of them can be near a turn.
        noteWarnings()
        run(steps)
        host.heard(from: host.session)
        talk()
        keepTime()
        await work?.value
    }

    private func talk(isAsking: Bool = false) {
        guard host != nil else { return }
        guard wire.isReachable else { return pair.contactChanged() }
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
        case .learn(let closures, let id):
            guard let session = host?.session, session.id == id else { return }
            await session.learn(closures)
        default: doNow(step)
        }
    }

    /// The other device only hears that the hike is here once it is on the disk. When it can't be, all goes on as before, and it is tried
    /// again later.
    private func follow(_ copy: HikeCopy, _ handed: HandedHike?) async {
        guard let host else { return }
        let id = copy.recording.id
        let isHere = host.session.map { $0.id == id && (!$0.isEnded || copy.isOver) } ?? false
        do {
            if isHere, let session = host.session {
                try await session.take(copy)
                pair.hasTaken(id, at: now())
                if session.isEnded { host.hasEnded() } else { host.hasChanged() }
            } else {
                guard host.session?.isEnded ?? true, !copy.isOver, let handed else { throw CancellationError() }
                try await host.follow(copy, on: handed)
                guard let session = host.session, session.id == id else { throw CancellationError() }
                // The pair has all of it already.
                _ = session.takeOpened()
                pair.hasTaken(id, at: now())
                session.partner = self
                session.isPartnerNew()
                lookForClosures(on: session)
            }
            (hasTakenOver, lateEnd, failed) = (false, nil, nil)
        } catch {
            if !(error is CancellationError), failed != id {
                failed = id
                let what = isHere ? "save" : "show"
                host.say("Couldn’t \(what) the hike from your \(ThisDevice.other). \(error.localizedDescription)")
            }
            run(pair.couldNotTake(id, at: now()))
        }
        talk()
        keepTime()
    }

    private func doNow(_ step: HikePair.Step) {
        // By now another hike can be open, and it isn't for that.
        guard let host, let session = host.session, session.id == step.hike else { return }
        switch step {
        case .append(let lines, let recording, let live):
            guard !session.isEnded else { return }
            if let live { self.live = live }
            session.append(lines, recording, live)
            guard session.isEnded else { return host.hasChanged() }
            // Now that it is saved.
            pair.update(session.recording)
            lateEnd = nil
            host.hasEnded()
        case .takeOver(let recording):
            hasTakenOver = true
            session.takeOver(recording)
            host.hasChanged()
        case .act(let kind, _): host.perform(kind)
        case .lead(let way, _): session.lead(way)
        case .end(let time, let isGuess, let id):
            guard let mine = pair.mine, mine.recording.id == id else { return }
            host.end(at: mine.end(at: time), fixes: mine.lines.count, isGuess: isGuess)
        case .drop:
            lateEnd = nil
            host.leave(isDeleted: true)
        case .ask(let end): lateEnd = end
        case .askIfStillHiking: host.askIfStillHiking()
        case .giveWay:
            host.leave(isDeleted: true)
            host.say("A hike is already under way on your \(ThisDevice.other). Here it is.")
        case .close:
            lateEnd = nil
            host.leave(isDeleted: false)
        case .around(let around, _): session.add(around)
        case .follow, .resume, .learn: break
        }
    }
}

extension HikePair.Step {
    fileprivate var isShort: Bool {
        switch self {
        case .follow, .resume, .learn: false
        default: true
        }
    }
}
