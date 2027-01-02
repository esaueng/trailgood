import CoreLocation
import Foundation
import Observation
import TrailKit
import WaterKit

/// The other device, for a hike that is on both (`HikeCompanion`).
@MainActor
protocol HikePartner: AnyObject {
    /// This device has recorded a fix.
    func recorded(_ line: RawFormat.GPSLine, on hike: UUID)
    /// A break has begun or ended, or the hike has got its name.
    func changed(_ recording: HikeRecording)
    /// The hiker wants this, and the other device records.
    func ask(for kind: HikeWord.Order.Kind)
    func lead(_ way: HikeWord.Way)
    func isWatched(_ isWatched: Bool, _ hike: UUID)
    func found(_ around: Surroundings)
    /// Tells the hiker, on one of the two devices or on both.
    /// - Parameters:
    ///   - what: The same on both devices for the same warning.
    ///   - time: So is this.
    func tell(_ warning: Warning, what: String, at time: Double)
}

/// One hike being followed: takes fixes from Core Location, saves them and updates the tracker. Or it takes them from the other
/// device, when that records.
@MainActor @Observable
final class HikeSession: Identifiable {
    /// Something the hiker has to fix before location works.
    enum Issue: Sendable {
        case off, denied, approximate

        /// Nil when nothing is wrong.
        init?(_ update: CLLocationUpdate) {
            if update.authorizationDeniedGlobally {
                self = .off
            } else if update.authorizationDenied || update.authorizationRestricted {
                self = .denied
            } else if update.accuracyLimited {
                self = .approximate
            } else {
                return nil
            }
        }

        var text: String {
            switch self {
            case .off: "Location Services is off. Turn it on in Settings."
            case .denied: "TrailGood can’t use your location. Allow it in Settings."
            case .approximate: "Precise Location is off for TrailGood. Turn it on in Settings."
            }
        }
    }

    private static let flushEvery = 15.0

    /// The hike as it began, which is the same on both devices, with what newer trails list as closed on it.
    private(set) var hike: Hike
    /// Without that. It is what the other device gets, and what is saved.
    private let begun: Hike
    /// Closed by trails that are newer than those the hike began with, of this device or of the other one. Nil while none is known.
    private(set) var closures: LaterClosures?
    /// Each time it learned of some. The last ones count.
    @ObservationIgnored private var learned: [LearnedClosures]
    private(set) var recording: HikeRecording
    /// The other device records, and this one shows and keeps what comes from there.
    private(set) var isFollowing: Bool
    /// The hike as the other device has it is being put in place of this one. Until that is on the disk this one goes on as before,
    /// only that nothing is written.
    @ObservationIgnored private var isTaking = false
    /// What the hiker does is up to the other device.
    var asksOther: Bool { isFollowing || isTaking }
    @ObservationIgnored weak var partner: (any HikePartner)?
    private(set) var tracker: HikeTracker
    /// What to tell the hiker now.
    private(set) var guidance: Guidance
    /// How long it still takes, and when that is.
    private(set) var estimate: Estimate?
    /// What is still to come of the walk, for the map. Nil when there is none to follow.
    private(set) var ahead: [[Coordinate]]?
    /// The heights along the walk, as it is drawn. Nil without a walk, and where they aren't known.
    private var heights: ElevationProfile?
    /// The walk as the watch draws it: where on it the hiker is, and what is closed on it. What was last known stays while nobody can
    /// say where that is. Nil without one way to walk it, and always on the phone.
    private(set) var line: WalkLine?
    /// Which way along it the way back goes, while that is shown. Nil when it goes another one, or nobody can tell.
    private(set) var wayOnLine: WalkLine.Way?
    /// The one way to walk the hike, when nothing on it is closed.
    @ObservationIgnored private var course: RouteCourse?
    /// How long it is, and how far it is along it to the next closed part, m. Nil when nobody knows.
    private(set) var lineLength: Double?
    private(set) var closedIn: Double?
    /// The same with a closed part on it, along which nobody is led.
    @ObservationIgnored private var closedWalk: ClosedWalk?
    /// Its heights to draw, and how much it goes up in all, m. Nil where they aren't known.
    struct Hill: Equatable {
        var shape: HillShape
        var up: Double
    }
    private(set) var hill: Hill?
    /// How far along the hiker was when that was worked out, m, and how long the walk was.
    @ObservationIgnored private var hillAt: (here: Double, length: Double)?
    /// The weather where the hiker is, from what is on the device. Nil until it is read, and always on the watch.
    private(set) var weather: HikeWeather?
    /// Looks it up. Set by whoever has weather.
    @ObservationIgnored var findWeather: (@MainActor (Coordinate, DateInterval) async -> HikeWeather?)? {
        didSet { lookAtWeather() }
    }
    /// The trails around a hiker who follows none. Nil until they are read, and always on a hike with a trail.
    private(set) var around: Surroundings?
    /// Looks them up. Set by whoever has the trails.
    @ObservationIgnored var findTrails: (@MainActor (Coordinate, [[Coordinate]]) async -> Surroundings?)? {
        didSet { lookAround() }
    }
    /// Finds where the walk could be left for another trail. Set by whoever has the trails.
    @ObservationIgnored var findTurns: (@MainActor (RouteCourse, [[Coordinate]]) async -> Turns?)? {
        didSet { lookForTurns() }
    }
    /// Nil until they are found, and without a walk to follow.
    @ObservationIgnored private var turns: TurnGuide?
    /// The one until now, while they are looked for again: what it has told isn't told again.
    @ObservationIgnored private var turnsBefore: TurnGuide?
    /// Of a hike that goes on, until they are found.
    @ObservationIgnored private var followAgain: FollowAgain?
    /// Takes the turn away in time when no other fix comes.
    @ObservationIgnored private var freshness: Task<Void, Never>?
    /// When the last fix was, also when it was too poor for the tracker.
    @ObservationIgnored private var newestFix: Double?
    @ObservationIgnored private var turnLook: (task: Task<Void, Never>, at: Double)?
    @ObservationIgnored private var turnLooks = 0
    /// There can be a notification of one that is still to come.
    @ObservationIgnored private var hasToldTurn = false
    @ObservationIgnored private var isLookingAround = false
    @ObservationIgnored private var fromOther: Surroundings?
    @ObservationIgnored private var isStill = false
    @ObservationIgnored private var weatherFrom: (place: Coordinate, at: Double)?
    @ObservationIgnored private var weatherLook: Task<Void, Never>?
    /// What goes up and down on the way back, how long that way was then, m, and whether it is being looked up.
    @ObservationIgnored private var back: (length: Double, climb: Climb?)?
    @ObservationIgnored private var isLookingBack = false
    /// Which way the hiker faces, degrees true. Nil when the phone doesn't know.
    private(set) var facing: Double?
    /// The last one that was known, for a map that is turned that way. Nil only while there has never been one.
    private(set) var lastFacing: Double?
    /// The hiker has asked for the way back.
    private(set) var wantsWayBack = false
    private(set) var issue: Issue?
    private(set) var isEnded = false
    private(set) var isSaved = false
    /// How far away the trail was, m, if the hike was started without knowing that this is too far.
    var farAway: Double?
    /// Set when fixes are not reaching storage, such as when the phone is full.
    private(set) var saveProblem: String?
    /// The hike goes on with newer trails, in which the route it began with can't be walked.
    var routeProblem: String? {
        // Closures that didn't all fit in a word needn't be on the route. `closureProblem` says what is known of them.
        if closureProblem != nil, closures?.blocksRoute == false { return nil }
        return recording.route != nil && hike.route == nil
            ? "Your route can’t be followed any more: a part of it is closed, or its trail is gone." : nil
    }
    /// A part of the trail turned out to be closed during the hike, and nobody can say which. When there was one around from the
    /// start, this one can be on the hiker's own route, which that one wasn't.
    var closureProblem: String? {
        let losesRoute = begun.route != nil && hike.route == nil && closures?.isUnplaced == true
        return hike.hasUnplacedClosure && (!begun.hasUnplacedClosure || losesRoute) ? Warning.unplaced : nil
    }

    nonisolated var id: UUID { sessionID }
    private nonisolated let sessionID: UUID
    private let store: HikeStore
    @ObservationIgnored private var writer: RawStreamWriter
    private let places: any PlaceSource
    /// What had been recorded when the hike was opened, for `HikeCompanion`. Only until that has taken it.
    @ObservationIgnored private var opened: [RawFormat.GPSLine]
    @ObservationIgnored private var wayAt = -Double.infinity
    /// Only set by tests.
    @ObservationIgnored var compass: any CompassSource = Compass.source
    /// The hiker is back at the start, or at the end of the walk, but goes on.
    private var walksOn = false
    private var warnings = Warnings()
    private var lookout = Lookout()
    /// What comes later, for as long as the band says it.
    private var caution: (what: Caution, since: Double)?
    /// All that was told of what comes later, the last one last.
    private(set) var cautions: [Caution] = []
    /// When something was last told, and when it was last looked at what comes.
    @ObservationIgnored private var toldAt = -Double.infinity
    /// Until then no turn is told: a warning of the other device counts as one of this one.
    @ObservationIgnored private var quietUntil = -Double.infinity
    @ObservationIgnored private var lookedOutAt = -Double.infinity
    /// `recording` has changed and could not be saved yet.
    private var isUnsaved = false
    /// Who has recorded which part, as it is on the disk.
    @ObservationIgnored private var savedStretches: [HikeRecording.Stretch]?
    private var ticks: Task<Void, Never>?
    private var lastFlush = Date.now.timeIntervalSince1970
    /// What shows this hike to someone who looks. For a moment that can be two pages, as one goes away slowly.
    @ObservationIgnored private var viewers: Set<UUID> = []
    /// Someone looks at the screen.
    var isWatched: Bool { !viewers.isEmpty }
    @ObservationIgnored private var guidedAt = -Double.infinity
    /// For a hike that has just started.
    private var tooFarCheck: TooFarCheck?

    /// - Parameters:
    ///   - edition: The one the hike is from. Only with that it can go on after the app was closed.
    ///   - isThere: The hiker is known to be near enough to start.
    ///   - pace: How fast the hiker usually is. The hike keeps it, whatever is learned meanwhile.
    static func start(
        _ hike: Hike, from edition: Edition, isThere: Bool, pace: PersonalPace, store: HikeStore,
        places: any PlaceSource = SystemPlaces()
    ) async throws -> HikeSession {
        var recording = HikeRecording(
            hike: hike, startedAt: Date.now.timeIntervalSince1970, edition: edition.number, pace: pace)
        recording.beginStretch(by: ThisDevice.side, after: 0)
        try store.save(recording)
        do {
            let ready = try await prepare(recording, hike: hike, store: store, isNew: true)
            // The hiker can have gone back meanwhile.
            try Task.checkCancellation()
            let session = HikeSession(begun: hike, recording: recording, ready, store: store, places: places)
            if !hike.hasNoTrail {
                session.tooFarCheck = TooFarCheck(hike: hike, startedAt: recording.startedAt, wasThere: isThere)
            }
            session.begin()
            return session
        } catch {
            try? store.delete(recording)
            throw error
        }
    }

    static func resume(
        _ recording: HikeRecording, hike: Hike, store: HikeStore, places: any PlaceSource = SystemPlaces()
    ) async throws -> HikeSession {
        var recording = recording
        let ready = try await prepare(recording, hike: hike, store: store)
        if recording.writer != ThisDevice.side.other {
            // The other device can have heard of more than was still written here.
            recording.beginStretch(by: ThisDevice.side, after: ready.lines.count)
        }
        let session = HikeSession(begun: hike, recording: recording, ready, store: store, places: places)
        // On a full device it goes on all the same, and is saved once there is room.
        session.savedStretches = nil
        session.saveRecording()
        session.begin()
        return session
    }

    /// Shows a hike that the other device records.
    static func follow(
        _ copy: HikeCopy, on handed: HandedHike, store: HikeStore, places: any PlaceSource = SystemPlaces()
    ) async throws -> HikeSession {
        let ready = try await prepare(copy, on: handed.hike, [], HikePaper(.hike, handed), store: store)
        let session = HikeSession(
            begun: handed.hike, recording: ready.recording ?? copy.recording, ready, store: store, places: places)
        session.begin()
        return session
    }

    private struct Ready: Sendable {
        var way: Way
        var learned: [LearnedClosures]
        var writer: RawStreamWriter
        var tracker: HikeTracker
        var closedWalk: ClosedWalk?
        var lines: [RawFormat.GPSLine]
        /// What the other device needs to follow it.
        var paper: HikePaper?
        /// As it is saved now. Only of one that came from the other device.
        var recording: HikeRecording?
        var followAgain: FollowAgain?
    }

    /// Shows a guide all of the hike as it was saved, so that it knows what the hiker has been told.
    private typealias FollowAgain = @Sendable (inout TurnGuide) -> Void

    /// A hike with all that is known to be closed on it, and what follows from that.
    private struct Way: Sendable {
        let hike: Hike
        let graph: TrailGraph
        let course: RouteCourse?
        let heights: ElevationProfile?

        init(_ begun: Hike, _ closures: LaterClosures?) {
            hike = begun.with(closures)
            graph = TrailGraph(hike: hike)
            heights = hike.course.flatMap(hike.elevation(along:))
            course = hike.course?.with(heights)
        }

        /// The tracker that a saved hike goes on with. It began without the closures, and learned of them on the way.
        func tracker(
            of begun: Hike, _ learned: [LearnedClosures],
            _ replay: (TrailGraph, RouteCourse?, HikeStore.Later) throws -> HikeTracker
        ) rethrows -> HikeTracker {
            let first = learned.isEmpty ? self : Way(begun, nil)
            return try replay(first.graph, first.course, (begun, learned))
        }
    }

    /// Everything that takes time or can go wrong comes before the hike is on the disk. Once it is, it only has to be shown.
    @concurrent
    private static func prepare(
        _ copy: HikeCopy, on hike: Hike, _ learned: [LearnedClosures] = [], _ paper: HikePaper? = nil, store: HikeStore
    ) async throws -> Ready {
        let learned = learned.isEmpty ? store.learned(of: copy.recording.id) : learned
        let way = Way(hike, learned.last?.closures)
        var tracker = way.tracker(of: hike, learned) { store.tracker(of: copy, on: $0, along: $1, later: $2) }
        resume(&tracker, of: copy.recording, lastFix: copy.lines.last?.ts)
        let recording = try store.take(copy, paper)
        return Ready(
            way: way, learned: learned, writer: store.writer(forTaken: copy), tracker: tracker,
            closedWalk: closedWalk(on: way.hike, after: copy.lines), lines: copy.lines, paper: paper,
            recording: recording, followAgain: followAgain(copy, on: hike, learned, way, store))
    }

    /// Repairs and replays what was saved, off the main thread: a day's hike is tens of thousands of fixes.
    @concurrent
    private static func prepare(
        _ recording: HikeRecording, hike: Hike, store: HikeStore, isNew: Bool = false
    ) async throws -> Ready {
        let writer = try store.writer(for: recording)
        let copy = try store.copy(of: recording)
        let lines = copy.lines
        // Without it the hike is only on this device, as on a full one.
        let paper = isNew ? try? HikePaper(.hike, HandedHike(hike, recording)) : store.paper(of: recording.id)
        if isNew, let paper { try? store.save(paper, of: recording.id) }
        let learned = store.learned(of: recording.id)
        let way = Way(hike, learned.last?.closures)
        var tracker = try way.tracker(of: hike, learned) {
            try store.tracker(of: recording, on: $0, along: $1, later: $2)
        }
        resume(&tracker, of: recording, lastFix: lines.last?.ts)
        return Ready(
            way: way, learned: learned, writer: writer, tracker: tracker,
            closedWalk: closedWalk(on: way.hike, after: lines),
            lines: lines, paper: paper, followAgain: followAgain(copy, on: hike, learned, way, store))
    }

    private nonisolated static func followAgain(
        _ copy: HikeCopy, on hike: Hike, _ learned: [LearnedClosures], _ way: Way, _ store: HikeStore
    ) -> FollowAgain? {
        guard way.course != nil, !copy.lines.isEmpty else { return nil }
        return { guide in
            _ = way.tracker(of: hike, learned) {
                store.tracker(of: copy, on: $0, along: $1, later: $2) { guide.followAgain($1, at: $0) }
            }
        }
    }

    /// As long as opening the hike took, so not on the main thread either.
    @concurrent
    private static func guide(_ turns: Turns, after before: TurnGuide?, _ followAgain: FollowAgain?) async -> TurnGuide
    {
        var guide = TurnGuide(turns, after: before)
        followAgain?(&guide)
        return guide
    }

    /// Only the watch draws it.
    private nonisolated static func closedWalk(on hike: Hike, after lines: [RawFormat.GPSLine]) -> ClosedWalk? {
        guard ThisDevice.side == .watch, var walk = ClosedWalk(hike) else { return nil }
        for line in lines { walk.ingest(line.fix) }
        return walk
    }

    private nonisolated static func resume(
        _ tracker: inout HikeTracker, of recording: HikeRecording, lastFix: Double?
    ) {
        let now = Date.now.timeIntervalSince1970
        // What has just come from the other device isn't old.
        if recording.writer != ThisDevice.side.other || now - (lastFix ?? 0) > freshFor { tracker.resume(at: now) }
    }

    private init(
        begun: Hike, recording: HikeRecording, _ ready: Ready, store: HikeStore, places: any PlaceSource
    ) {
        self.begun = begun
        (hike, learned, closures) = (ready.way.hike, ready.learned, ready.learned.last?.closures)
        self.recording = recording
        isFollowing = recording.writer == ThisDevice.side.other
        (self.places, opened, paper) = (places, ready.lines, ready.paper)
        (tracker, writer, course, heights) = (ready.tracker, ready.writer, ready.way.course, ready.way.heights)
        (closedWalk, followAgain) = (ready.closedWalk, ready.followAgain)
        self.store = store
        savedStretches = recording.stretches
        guidance = Guidance(ready.tracker, on: ready.way.hike, facing: nil, wantsWayBack: false, walksOn: false)
        ahead = ready.tracker.ahead
        sessionID = recording.id
    }

    // MARK: On two devices

    /// A place from the other device that is older than this, s, says nothing of where the hiker is now.
    private nonisolated static let freshFor = 90.0
    /// What was noticed longer ago than this, s, isn't told any more: a long way can come at once.
    private static let tellsFor = 60.0

    /// All that was recorded until the hike was opened, for `HikeCompanion` to begin with.
    @ObservationIgnored private(set) var paper: HikePaper?

    func takeOpened() -> HikeCopy {
        defer { opened = [] }
        return HikeCopy(recording, lines: opened)
    }

    /// The other device has recorded this. The hike can have ended with it.
    func append(_ lines: [RawFormat.GPSLine], _ recording: HikeRecording, _ live: HikeWord.Live?) {
        guard isFollowing, !isEnded else { return }
        var recording = recording
        recording.keepNotes(of: self.recording)
        let last = lines.last?.ts ?? live?.asOf ?? 0
        var events: [HikeTracker.Event] = []
        /// When each of them was. Many fixes can come at once.
        var times: [String: Double] = [:]
        let isNew = self.recording != recording
        // As when the hike is replayed, so that both have the same.
        var edges = recording.edges.dropFirst(self.recording.edges.count)
        func takeEdges(until time: Double) {
            while let edge = edges.first, edge.isPause ? edge.at < time : edge.at <= time {
                if edge.isPause { tracker.pause(at: edge.at) } else { tracker.goOn(at: edge.at) }
                edges.removeFirst()
            }
        }
        for line in lines {
            takeEdges(until: line.ts)
            writer.append(line)
            closedWalk?.ingest(line.fix)
            let new = tracker.ingest(line.fix)
            newestFix = line.ts
            turns?.follow(tracker, newest: line.ts)
            if last - line.ts <= Self.tellsFor {
                events += new
                for event in new { times["\(event)"] = line.ts }
            }
        }
        takeEdges(until: .infinity)
        if recording.endedAt != nil { return close(recording) }
        self.recording = recording
        if let live {
            if !recording.isPaused { events += tracker.tick(at: live.asOf) }
            tracker.setStill(live.isStill)
        }
        if isNew { saveRecording() }
        let ahead = tracker.ahead
        if ahead != self.ahead { self.ahead = ahead }
        lookAround()
        let wasBack = guidance.now == .back
        if !lines.isEmpty { guide() }
        tell(events, at: times)
        if wantsWayBack, guidance.now == .back, !wasBack { announce(.backAtStart) }
        tellTurn()
    }

    /// The hike goes on as the other device has it, or is over there. Only once that is on the disk: when it throws, this one goes on
    /// as before, with all that was recorded meanwhile.
    func take(_ copy: HikeCopy) async throws {
        // What was recorded here stays beside it, so all of that has to be on the disk first.
        guard write() else { throw CocoaError(.fileWriteOutOfSpace) }
        isTaking = true
        defer { isTaking = false }
        let ready = try await Self.prepare(copy, on: begun, learned, store: store)
        stopLocating()
        recording = ready.recording ?? copy.recording
        (savedStretches, isUnsaved, saveProblem) = (recording.stretches, false, nil)
        (tracker, writer, closedWalk) = (ready.tracker, ready.writer, ready.closedWalk)
        if copy.isOver {
            stop()
            return isSaved = true
        }
        isFollowing = true
        ahead = tracker.ahead
        guide()
    }

    /// There is no contact with the device that recorded, so this one goes on.
    func takeOver(_ recording: HikeRecording) {
        guard isFollowing, !isEnded else { return }
        (self.recording, isFollowing) = (recording, false)
        tracker.resume(at: Date.now.timeIntervalSince1970)
        saveRecording()
        if !recording.isPaused { locate() }
        guide()
    }

    /// What was said on the other device.
    func lead(_ way: HikeWord.Way) {
        (wantsWayBack, walksOn, wayAt) = (way.wantsWayBack, way.walksOn, way.at)
        guide()
    }

    /// The other device never has more than this one has on its disk.
    func keepAll() { write() }

    /// No fix is written before it is on the disk who has recorded it. Else a file could have parts of two ways in it that nobody
    /// can tell apart later.
    private func mayWrite() -> Bool {
        if isTaking { return false }
        if savedStretches != recording.stretches { saveRecording() }
        return savedStretches == recording.stretches
    }

    /// False when anything still isn't on the disk.
    @discardableResult
    private func write() -> Bool { mayWrite() && writer.flushAndWait() }

    /// How it is here, for the other device.
    var live: HikeWord.Live {
        HikeWord.Live(
            asOf: Date.now.timeIntervalSince1970, isStill: isStill, isBlind: issue != nil,
            isNotSaving: saveProblem != nil)
    }

    /// The hike is over on the other device, and all of it is here. It is only over here once it is saved. Until then the other device
    /// says it again.
    private func close(_ ended: HikeRecording) {
        recording = ended.goingOn(with: recording.pace)
        guard write(), (try? store.save(ended)) != nil else {
            (isUnsaved, saveProblem) = (true, Self.notSaving)
            return
        }
        recording = ended
        stop()
        isSaved = true
    }

    /// It is on both devices now. What was said before that has to be said again.
    func isPartnerNew() {
        partner?.isWatched(isWatched && !isEnded, id)
        if let around, !isFollowing { partner?.found(around) }
    }

    /// The trails that the other device knows around the hiker are never left out here.
    func add(_ other: Surroundings) {
        fromOther = other
        guard hike.hasNoTrail, let around else { return }
        show(around)
    }

    // MARK: Closed since it began

    /// What newer trails list as closed on the way, for `HikeCompanion` to look for.
    func laterClosures(in edition: Edition) async -> LaterClosures? {
        await edition.laterClosures(on: begun, from: recording.edition)
    }

    /// From here on the hike warns of that too. It is noted beside the hike, so that one that goes on after a crash knows it. Nothing that
    /// is saved in the end depends on it. Never while `take` is at work: `HikeCompanion` does one after the other.
    func learn(_ new: LaterClosures) async {
        guard !isEnded, new.adds(to: closures) else { return }
        let (way, walk) = await Self.way(begun, new)
        guard !isEnded else { return }
        learned.append(LearnedClosures(new, at: Date.now.timeIntervalSince1970, by: tracker))
        // On a full device it counts all the same, until the app is closed. Then it is looked up again.
        try? store.save(learned, of: id)
        let (wasShut, wasClosed, hadRoute) = (hike.isShut, hike.access.status == .closed, hike.route != nil)
        (hike, closures, course, heights) = (way.hike, new, way.course, way.heights)
        var next = walk
        next?.goOn(from: tracker, or: closedWalk)
        closedWalk = next
        let events = tracker.learn(way.graph, keepsWalk: way.course != nil)
        ahead = tracker.ahead
        hillAt = nil
        turnLooks = 0
        lookForTurns()
        if closedWalk == nil, course == nil {
            (line, lineLength, closedIn, hill) = (nil, nil, nil, nil)
        }
        guide()
        tell(events)
        // Wherever the hiker is on it. All of it is more than the part they were told of.
        let isClosed = hike.access.status == .closed
        let losesRoute = hadRoute && hike.route == nil && new.isUnplaced
        if hike.isShut, !wasShut || isClosed && !wasClosed || losesRoute {
            toldAt = Date.now.timeIntervalSince1970
            announce(
                Warning(shut: hike, guidance(facing: nil), estimate), what: isClosed ? "closed" : "shut",
                at: tracker.lastFix?.t ?? recording.startedAt)
        }
    }

    @concurrent
    private static func way(_ begun: Hike, _ closures: LaterClosures) async -> (Way, ClosedWalk?) {
        let way = Way(begun, closures)
        return (way, closedWalk(on: way.hike, after: []))
    }

    // MARK: For the sheet

    /// Left, finish and pace, or what is sure when nobody can say how far it still is.
    func figures(at now: Date = .now) -> HikeFigures {
        HikeFigures(
            guidance, estimate, tracker, duration: recording.duration(at: now.timeIntervalSince1970),
            isLocated: issue == nil)
    }

    func times(at now: Date = .now) -> HikeTimes {
        let now = now.timeIntervalSince1970
        return HikeTimes(estimate, tracker, duration: recording.duration(at: now), at: now)
    }

    /// The heights of the walk as the hiker walks it, and where they are on that, m from its beginning. Nil without a walk to
    /// follow, where the heights aren't known, and whenever nobody can say how far along the hiker is.
    var elevation: (profile: ElevationProfile, here: Double)? {
        guard case .onRoute = guidance.now else { return nil }
        return heights.flatMap(tracker.elevation)
    }

    /// How much there is still to go up, m. Nil when that isn't known.
    var climbLeft: Double? {
        if case .onRoute(let place) = guidance.now { place.climb?.up } else { nil }
    }

    /// Rain, sunset and the end, the first one first.
    func upcoming(at now: Date = .now) -> [Upcoming] {
        Upcoming.all(
            at: now, place: tracker.lastFix?.coordinate ?? hike.start, weather: weather,
            finish: estimate.map { Date(timeIntervalSince1970: $0.finish) }, isBack: goal == .start)
    }

    // MARK: Weather

    /// Weather is looked up again after so long, s, or so far, m.
    private static let weatherLasts = (time: 600.0, distance: 3000.0)

    /// Takes the weather that is on the device now. It never asks for a newer one.
    func lookAtWeather() {
        guard !isEnded, let findWeather, let place = tracker.lastFix?.coordinate ?? hike.start else { return }
        let now = Date.now
        weatherFrom = (place, now.timeIntervalSince1970)
        weatherLook?.cancel()
        weatherLook = Task { [weak self] in
            let found = await findWeather(place, DateInterval(start: now, duration: 12 * 3600))
            guard let self, !Task.isCancelled else { return }
            if weather == nil, let found {
                // Not now, as one may have begun while the app was closed.
                lookout.begin(with: found.known, at: Date(timeIntervalSince1970: recording.startedAt))
            }
            weather = found
        }
    }

    private func renewWeather(at now: Double) {
        guard findWeather != nil else { return }
        // Without a trail nobody knew the place before.
        guard let from = weatherFrom else { return lookAtWeather() }
        let hasMoved = tracker.lastFix.map { $0.coordinate.distance(to: from.place) > Self.weatherLasts.distance }
        if now - from.at > Self.weatherLasts.time || hasMoved == true { lookAtWeather() }
    }

    // MARK: Trails around

    /// Without a trail to follow: finds the trails around the hiker, and again once they have come half as far as it looked.
    private func lookAround() {
        guard hike.hasNoTrail, !isEnded, !isLookingAround, let findTrails, let place = tracker.lastFix?.coordinate,
            around.map({ $0.middle.distance(to: place) > $0.reach / 2 }) ?? true
        else { return }
        isLookingAround = true
        let path = tracker.path
        Task { [weak self] in
            let found = await findTrails(place, path)
            guard let self else { return }
            isLookingAround = false
            guard !isEnded, let found else { return }
            // Where it began.
            if around == nil, !isFollowing, recording.hikeName == Self.noName, let place = found.place {
                recording.hikeName = "\(Self.noName) near \(place)"
                saveRecording()
                partner?.changed(recording)
            }
            partner?.found(found)
            show(found)
        }
    }

    private func show(_ found: Surroundings) {
        let found = fromOther.map(found.and) ?? found
        around = found
        let events = tracker.lookOut(on: found.graph)
        guide()
        tell(events)
    }

    /// The name of a hike without a trail, until it is known near which place it began.
    static let noName = "Hike"

    /// What is around the hiker, as a map shows it. On a hike with a trail that is the trail.
    ///
    /// - Parameter withTrails: For a map that has no other trails.
    func shown(withTrails: Bool) -> Hike { around?.hike(named: hike.name, withTrails: withTrails) ?? hike }

    // MARK: What the hiker does

    func lead(back: Bool) {
        wantsWayBack = back
        // Whoever turns around has read it.
        if back { (caution, lookedOutAt) = (nil, -.infinity) }
        guide()
        sayWay()
    }

    private func sayWay() {
        wayAt = Date.now.timeIntervalSince1970
        partner?.lead(.init(wantsWayBack: wantsWayBack, walksOn: walksOn, at: wayAt))
    }

    /// Back at the start, or at the end of the walk, the hike isn't over yet.
    func walkOn() {
        (walksOn, wantsWayBack) = (true, false)
        guide()
        sayWay()
    }

    /// Nothing counts until `goOn`, and the phone stops looking where the hiker is.
    func pause() {
        guard !isEnded, !recording.isPaused else { return }
        if asksOther { return partner?.ask(for: .pause) ?? () }
        let now = Date.now.timeIntervalSince1970
        recording.pause(at: now)
        tracker.pause(at: now)
        stopLocating()
        // First the way here, so that being closed now loses none of it. On a full phone that fails, and then the break
        // is still worth saving.
        let isWritten = write()
        saveRecording()
        if !isWritten { saveProblem = Self.notSaving }
        guide()
        partner?.changed(recording)
    }

    func goOn() {
        guard !isEnded, recording.isPaused else { return }
        if asksOther { return partner?.ask(for: .goOn) ?? () }
        let now = Date.now.timeIntervalSince1970
        recording.goOn(at: now)
        tracker.goOn(at: now)
        saveRecording()
        locate()
        guide()
        partner?.changed(recording)
    }

    /// Too little to be worth keeping: most likely started by accident.
    var isTiny: Bool {
        let now = Date.now.timeIntervalSince1970
        return HikeRecording.isTiny(distance: tracker.end(at: now).distance, duration: recording.duration(at: now))
    }

    private func saveRecording() {
        if isTaking { return isUnsaved = true }
        do {
            try store.save(recording)
            (isUnsaved, savedStretches) = (false, recording.stretches)
        } catch {
            isUnsaved = true
            saveProblem = Self.notSaving
        }
    }

    private static let notSaving = "Your hike isn’t being saved. Free some space on your \(ThisDevice.name)."

    /// Ends the hike and deletes what was recorded.
    func discard() throws {
        stop()
        writer.flushAndWait()
        try store.delete(recording)
    }

    /// Ends and saves the hike. False if it could not be saved: it stays open so nothing is lost.
    /// - Parameters:
    ///   - end: Where it was over, when that isn't here and now.
    ///   - fixes: How many there are.
    @discardableResult
    func end(at end: HikeTracker.End? = nil, fixes: Int? = nil, isGuess: Bool = false) -> Bool {
        guard !isEnded else { return true }
        if isTaking {
            partner?.ask(for: .end)
            return false
        }
        let end = end ?? tracker.end(at: Date.now.timeIntervalSince1970)
        var ended = recording
        ended.end(end, fixes: fixes, isGuess: isGuess)
        do {
            guard write() else { throw CocoaError(.fileWriteUnknown) }
            try store.save(ended)
        } catch {
            saveProblem = "This hike isn’t saved yet. Free some space on your \(ThisDevice.name), then try again."
            return false
        }
        recording = ended
        stop()
        isSaved = true
        partner?.changed(recording)
        return true
    }

    /// The same for a hike that is long over, as the hiker says. When that was, only the other device may know.
    func endWhereLastHeard() -> Bool {
        guard let copy = try? store.copy(of: recording) else { return false }
        let last = copy.lines.last?.ts ?? recording.startedAt
        return end(at: copy.end(at: last), fixes: copy.lines.count, isGuess: true)
    }

    /// How much a saved hike went up, m, as its page on the phone says it. It takes a moment.
    func climbed() async -> Double? {
        guard isSaved else { return nil }
        return await Self.climb(of: recording, on: hike, in: store)
    }

    @concurrent
    private static func climb(of recording: HikeRecording, on hike: Hike, in store: HikeStore) async -> Double? {
        (try? store.climb(of: recording, over: hike.heights))?.up
    }

    private func stop() {
        isEnded = true
        ticks?.cancel()
        turnLook?.task.cancel()
        freshness?.cancel()
        turns = nil
        forgetTurn()
        compass.stop()
        stopLocating()
    }

    func flush() { if mayWrite() { writer.flush() } }

    // MARK: Location

    private func begin() {
        guide()
        if !recording.isPaused, !isFollowing { locate() }
        ticks = Task { [weak self] in
            while !Task.isCancelled {
                let tick = self.flatMap { $0.isWatched ? nil : ThisDevice.unseenTick } ?? ThisDevice.tick
                try? await Task.sleep(for: tick, tolerance: tick / 4)
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
        // For one from the other device the hiker is told first what that is for.
        if !isFollowing { Announcer.prepare() }
    }

    /// The compass only runs while someone looks at the screen.
    func watch(_ isSeen: Bool, by viewer: UUID) {
        if isSeen { viewers.insert(viewer) } else { viewers.remove(viewer) }
        partner?.isWatched(isWatched && !isEnded, id)
        guard isWatched, !isEnded else { return compass.stop() }
        // Nothing on the screen may be from while it was off.
        guide()
        compass.start { [weak self] in
            // Walking, GPS knows better which way the hiker goes.
            guard let self, !self.tracker.isWalking else { return }
            self.guide()
        }
    }

    private func stopLocating() {
        places.stop()
        issue = nil
    }

    private func locate() { places.start { [weak self] in self?.receive($0) } }

    private func receive(_ update: PlaceUpdate) {
        guard !isFollowing, !isEnded else { return }
        issue = update.issue
        isStill = update.isStill
        let wasBack = guidance.now == .back
        if let line = update.line {
            if recording.takes(line.fix) {
                writer.append(line)
                partner?.recorded(line, on: id)
                closedWalk?.ingest(line.fix)
                let events = tracker.ingest(line.fix)
                newestFix = line.ts
                turns?.follow(tracker, newest: line.ts)
                let ahead = tracker.ahead
                if ahead != self.ahead { self.ahead = ahead }
                tell(events)
            }
            lookAround()
            // Also with a place too rough to follow the trail by.
            if let away = tooFarCheck?.distanceIfTooFar(line.fix) { farAway = away }
        }
        tracker.setStill(update.isStill)
        if mustGuide { guide() }
        // Led back to the start of a walk that goes on from there.
        if wantsWayBack, guidance.now == .back, !wasBack { announce(.backAtStart) }
        tellTurn()
    }

    /// With the screen off nobody reads it, and every warning works it out for itself. Then it is only kept in step.
    private var mustGuide: Bool {
        guard !isWatched, let every = ThisDevice.unseenTick else { return true }
        return Date.now.timeIntervalSince1970 - guidedAt >= Double(every.components.seconds)
    }

    private func tick() {
        let now = Date.now.timeIntervalSince1970
        // While the other device records, only that knows whether GPS is lost.
        if !isFollowing { tell(tracker.tick(at: now)) }
        if turns?.tick(at: now, tracker) == true { guide() }
        reckon(at: now)
        renewWeather(at: now)
        lookOut(at: now)
        guard now - lastFlush >= Self.flushEvery, !isTaking else { return }
        lastFlush = now
        flush()
        if isUnsaved { saveRecording() }
        saveProblem = writer.status.lastError == nil && !isUnsaved ? nil : Self.notSaving
    }

    private func guide() {
        guidedAt = Date.now.timeIntervalSince1970
        if !tracker.isBackAtStart, !tracker.isAtEnd { walksOn = false }
        facing = recording.isPaused ? nil : tracker.isWalking ? tracker.heading : compass.direction
        if let known = facing ?? (lastFacing == nil ? tracker.heading : nil), known != lastFacing { lastFacing = known }
        turns?.tick(at: guidedAt, tracker)
        turns?.face(facing, isWalking: tracker.isWalking)
        var new = guidance(facing: facing)
        // What is told says what comes. Only who looks at the screen now could take a hand there for another way.
        new.turn = turns?.seen
        guidance = new
        lookBack()
        reckon(at: Date.now.timeIntervalSince1970)
        if ThisDevice.side == .watch { draw() }
        keepFresh()
    }

    /// `tick` comes too seldom for that on the watch. With the screen off nobody reads it.
    private func keepFresh() {
        guard freshness == nil, isWatched, !isEnded, let end = turns?.isFresh(until: tracker) else { return }
        freshness = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(end - Date.now.timeIntervalSince1970, 0) + 0.05))
            guard !Task.isCancelled, let self else { return }
            freshness = nil
            guide()
        }
    }

    /// Works out what the watch draws of the walk.
    private func draw() {
        var next = line
        if let closedWalk {
            let now = closedWalk.line
            next = WalkLine(here: now.here ?? line?.here, closed: now.closed)
            lineLength = closedWalk.length
        } else if case .on(let place) = tracker.onRoute, place.total > 0 {
            next = WalkLine(here: 1 - place.left / place.total)
            lineLength = place.total
        } else if next == nil, tracker.ahead != nil {
            next = WalkLine()
        }
        if next != line { line = next }
        let way = wayBackOnLine
        if way != wayOnLine { wayOnLine = way }
        let ahead = tracker.status == .onTrail ? closedWalk?.closedAhead : nil
        if ahead != closedIn { closedIn = ahead }

        // Where the hiker began and which way round they go hardly ever changes, so not at every fix.
        let (here, length) = ((line?.here ?? 0) * (lineLength ?? 0), lineLength ?? 0)
        if hill != nil, let hillAt, abs(hillAt.here - here) < 25, abs(hillAt.length - length) < 1 { return }
        guard
            let profile = closedWalk?.profile
                ?? heights.flatMap({ tracker.elevation($0)?.profile ?? (hill == nil ? $0 : nil) })
        else { return }
        hillAt = (here, length)
        let new = Hill(shape: HillShape(profile), up: profile.climb)
        if new != hill { hill = new }
    }

    private var wayBackOnLine: WalkLine.Way? {
        guard guidance.showsWayBack, let back = guidance.wayBack else { return nil }
        if let closedWalk { return closedWalk.way(back: back) }
        guard let course, let lineLength, let ahead = tracker.ahead else { return nil }
        return line?.way(back: back, of: lineLength, ahead: ahead, on: course)
    }

    /// It gets later also while nothing else changes.
    private func reckon(at now: Double) {
        let isSame = goal == Goal(guidance)
        goal = Goal(guidance)
        let next = guidance.forecast.map {
            isSame ? estimate?.next($0, at: now) ?? Estimate($0, at: now) : Estimate($0, at: now)
        }
        if next != estimate { estimate = next }
    }

    /// What the estimate is for. One for the way back doesn't go on from one for the walk.
    private enum Goal {
        case walk, start
        init(_ guidance: Guidance) { if case .onRoute = guidance.now { self = .walk } else { self = .start } }
    }
    private var goal = Goal.start

    private func guidance(facing: Double?) -> Guidance {
        // A way that is much shorter or longer than the one that was looked up is another one.
        let length = tracker.wayBack?.length
        let climb = back.flatMap { back in
            length.map { abs($0 - back.length) <= Self.sameWayBack } == true ? back.climb : nil
        }
        var guidance = Guidance(
            tracker, on: hike, facing: facing, wantsWayBack: wantsWayBack, walksOn: walksOn
        ) { _ in climb }
        guidance.caution = caution?.what
        guidance.turn = turns?.next
        return guidance
    }

    /// The climb of the way back is looked up again when that is so much shorter or longer, m, and counts for one that differs by
    /// less than this.
    private static let newWayBack = 100.0
    private static let sameWayBack = 300.0

    /// Looks up how much the way back climbs, not on the main thread.
    private func lookBack() {
        guard hike.heights != nil, !isLookingBack, let way = guidance.wayBack,
            back.map({ abs($0.length - way.length) > Self.newWayBack }) ?? true
        else { return }
        isLookingBack = true
        Task { [weak self, hike] in
            let climb = await Self.climb(along: way.line, on: hike)
            self?.isLookingBack = false
            self?.back = (way.length, climb)
        }
    }

    @concurrent
    private static func climb(along line: [Coordinate], on hike: Hike) async -> Climb? {
        hike.elevation(along: line).map { Climb(up: $0.climb, down: $0.descent) }
    }

    // MARK: Warnings

    /// - Parameter times: When each of them was, if that isn't now.
    private func tell(_ events: [HikeTracker.Event], at times: [String: Double] = [:]) {
        // Led back, the hiker has arrived.
        if events.contains(.backAtStart) { wantsWayBack = false }
        if events.contains(.onClosed), let last = learned.indices.last {
            learned[last].told(at: Date.now.timeIntervalSince1970, by: tracker)
            try? store.save(learned, of: id)
        }
        let now = warnings.toTell(events, by: tracker)
        guard !now.isEmpty else { return }
        guide()
        // Whatever it is, a turn from before is no longer the next thing to know.
        forgetTurn()
        for event in now { announce(event, at: times["\(event)"]) }
    }

    private func announce(_ event: HikeTracker.Event, at time: Double? = nil) {
        // The band says it all the same.
        guard WarningChoices.choice.value.wants(event) else { return }
        // Something else matters more now, such as the way back.
        if event == .offRoute, !guidance.now.isOffRoute { return }
        if event == .endOfRoute, guidance.now != .routeEnd { return }
        toldAt = Date.now.timeIntervalSince1970
        // Nobody knows which way a hiker faces when they read it.
        announce(
            Warning(event, guidance(facing: nil), estimate, on: hike), what: "\(event)",
            at: time ?? tracker.lastFix?.t ?? recording.startedAt)
    }

    private func announce(_ warning: Warning, what: String, at time: Double) {
        if let partner { partner.tell(warning, what: what, at: time) } else { Announcer.announce(warning) }
    }

    // MARK: Turns

    /// Once for the whole walk, and again when something on it turns out to be closed. Until then no turn is said.
    private func lookForTurns() {
        turnLook?.task.cancel()
        (turnsBefore, turns) = (turns ?? turnsBefore, nil)
        guard !isEnded, let findTurns, let course else { return }
        turnLooks += 1
        let closed = hike.lines(.closed)
        let task = Task { [weak self] in
            let found = await findTurns(course, closed)
            guard let self, !Task.isCancelled, !isEnded, let found else { return }
            let guide = await Self.guide(found, after: turnsBefore, followAgain)
            guard !Task.isCancelled, !isEnded else { return }
            (turns, turnsBefore, followAgain) = (guide, nil, nil)
            // There can still be a notification of that one.
            if guide.isAwaited { hasToldTurn = true }
            turns?.follow(tracker, newest: newestFix)
            self.guide()
        }
        turnLook = (task, Date.now.timeIntervalSince1970)
    }

    /// The trails may not have been there yet. It is tried again so often, s, and only a few times.
    private static let looksForTurns = (every: 60.0, times: 5)

    /// A turn that is still to come, with nothing else told just before. So it is never felt or heard together with a warning.
    private var mayTellTurn: Bool { guidance.turn != nil && mayTellTurnIn <= 0 }
    /// How long it is still too soon after a warning, s.
    var mayTellTurnIn: Double {
        let now = Date.now.timeIntervalSince1970
        return max(toldAt + quietBeforeTurn, quietUntil, now) - now
    }

    /// A warning is told now that isn't counted here yet: by the other device, or here after a wait for that. No turn comes right after it.
    /// - Parameter wait: It can take that much longer until the hiker gets it, s.
    func isWarned(after wait: Double = 0) {
        quietUntil = max(quietUntil, Date.now.timeIntervalSince1970 + wait + Self.quiet)
    }

    /// So long after a warning, s. Tests walk faster than anybody.
    @ObservationIgnored var quietBeforeTurn = HikeSession.quiet

    /// The turn the hiker was to be told of a moment ago still is.
    var isTurnAwaited: Bool { mayTellTurn && turns?.isAwaited == true && turns?.next != nil }

    /// It wasn't told, as something else went before it. While there is still time it can be.
    func turnWasNotTold() {
        turns?.takeBack()
        turnsBefore?.takeBack()
    }

    private func tellTurn() {
        let now = Date.now.timeIntervalSince1970
        guard let turns else {
            if course != nil, let last = turnLook?.at, now - last >= Self.looksForTurns.every,
                turnLooks < Self.looksForTurns.times
            {
                lookForTurns()
            }
            return
        }
        if !turns.isAwaited { forgetTurn() }
        // Many fixes from the other device can come at once, and the last one can be from a while ago.
        guard turns.isDue, let at = tracker.lastFix?.t, now - at <= Self.quiet else { return }
        guide()
        guard mayTellTurn else { return }
        self.turns?.tell()
        guard WarningChoices.choice.value.turns else { return }
        hasToldTurn = true
        announce(Warning(turn: guidance(facing: nil)), what: HikeWord.Told.turn, at: at)
    }

    private func forgetTurn() {
        guard hasToldTurn else { return }
        hasToldTurn = false
        Warning.forgetTurn()
    }

    // MARK: What comes later

    /// The band says it for so long, s, or until the hiker turns around. It is looked for this often, and nothing is told so
    /// soon after something else.
    private static let cautionLasts = 120.0
    private static let lookOutEvery = 15.0
    private static let quiet = 10.0

    /// One thing at a time, and never while there is something about the trail to tell: a closed part goes before all of it. Only an
    /// official alert doesn't wait until the rain or the battery has been told for long enough.
    private func lookOut(at now: Double) {
        if let since = caution?.since, now - since >= Self.cautionLasts {
            // What had to wait for it is looked for right away.
            (caution, lookedOutAt) = (nil, -.infinity)
            guide()
        }
        guard now - lookedOutAt >= Self.lookOutEvery, now - toldAt >= Self.quiet, mayTellCaution,
            let place = tracker.lastFix?.coordinate
        else { return }
        lookedOutAt = now
        let isGoingBack = wantsWayBack && guidance.wayBack != nil
        let isAlong = if case .onRoute(let place) = guidance.now { place.forecast } else { TimeForecast?.none }
        let way = guidance.wayBack.flatMap { tracker.forecast(for: $0.length, climb: back?.climb) }
        let next = lookout.look(
            Lookout.Now(
                time: Date(timeIntervalSince1970: now), place: place, out: recording.duration(at: now), end: isAlong,
                back: way, isGoingBack: isGoingBack, forecast: weather?.forecast, alerts: weather?.alerts,
                battery: ThisDevice.battery), for: WarningChoices.choice.value.kinds, over: caution?.what)
        guard let next else { return }
        caution = (next, now)
        cautions.append(next)
        toldAt = now
        guide()
        announce(Warning(next), what: next.kind.rawValue, at: now)
    }

    private var mayTellCaution: Bool {
        guard issue == nil, !recording.isPaused, !guidance.isNearClosed, guidance.closedNearby == nil else {
            return false
        }
        return switch guidance.now {
        case .offTrail, .offRoute: true
        default: BandText.isCalm(guidance)
        }
    }
}

extension Guidance.Now {
    fileprivate var isOffRoute: Bool { if case .offRoute = self { true } else { false } }
}
