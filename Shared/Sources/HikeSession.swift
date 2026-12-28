import CoreLocation
import Foundation
import Observation
import TrailKit
import WaterKit

/// One hike being followed: takes fixes from Core Location, saves them and updates the tracker.
/// The location handling follows MadeGood's `VoyageRecorder` and `LocationSource`.
@MainActor @Observable
final class HikeSession: Identifiable {
    /// Something the hiker has to fix before location works.
    enum Issue {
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

    let hike: Hike
    private(set) var recording: HikeRecording
    private(set) var tracker: HikeTracker
    /// What to tell the hiker now.
    private(set) var guidance: Guidance
    /// How long it still takes, and when that is.
    private(set) var estimate: Estimate?
    /// What is still to come of the walk, for the map. Nil when there is none to follow.
    private(set) var ahead: [[Coordinate]]?
    /// The heights along the walk, as it is drawn. Nil without a walk, and where they aren't known.
    private let heights: ElevationProfile?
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
    @ObservationIgnored private var isLookingAround = false
    @ObservationIgnored private var weatherFrom: (place: Coordinate, at: Double)?
    @ObservationIgnored private var weatherLook: Task<Void, Never>?
    /// What goes up and down on the way back, how long that way was then, m, and whether it is being looked up.
    @ObservationIgnored private var back: (length: Double, climb: Climb?)?
    @ObservationIgnored private var isLookingBack = false
    /// Which way the hiker faces, degrees true. Nil when the phone doesn't know.
    private(set) var facing: Double?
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
        recording.route != nil && hike.route == nil
            ? "Your route can’t be followed any more: a part of it is closed, or its trail is gone." : nil
    }

    nonisolated var id: UUID { sessionID }
    private nonisolated let sessionID: UUID
    private let store: HikeStore
    private let writer: RawStreamWriter
    private let compass = Compass()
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
    @ObservationIgnored private var lookedOutAt = -Double.infinity
    /// `recording` has changed and could not be saved yet.
    private var isUnsaved = false
    private var updates: Task<Void, Never>?
    private var ticks: Task<Void, Never>?
    private var service: CLServiceSession?
    private var background: CLBackgroundActivitySession?
    private var lastFlush = Date.now.timeIntervalSince1970
    /// Someone looks at the screen.
    @ObservationIgnored private var isWatched = false
    @ObservationIgnored private var guidedAt = -Double.infinity
    /// For a hike that has just started.
    private var tooFarCheck: TooFarCheck?

    /// - Parameters:
    ///   - edition: The one the hike is from. Only with that it can go on after the app was closed.
    ///   - isThere: The hiker is known to be near enough to start.
    ///   - pace: How fast the hiker usually is. The hike keeps it, whatever is learned meanwhile.
    static func start(
        _ hike: Hike, from edition: Edition, isThere: Bool, pace: PersonalPace, store: HikeStore
    ) async throws -> HikeSession {
        let recording = HikeRecording(
            hike: hike, startedAt: Date.now.timeIntervalSince1970, edition: edition.number, pace: pace)
        try store.save(recording)
        do {
            let ready = try await prepare(recording, hike: hike, store: store)
            // The hiker can have gone back meanwhile.
            try Task.checkCancellation()
            let session = HikeSession(hike: hike, recording: recording, ready, store: store)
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

    static func resume(_ recording: HikeRecording, hike: Hike, store: HikeStore) async throws -> HikeSession {
        let ready = try await prepare(recording, hike: hike, store: store)
        let session = HikeSession(hike: hike, recording: recording, ready, store: store)
        session.begin()
        return session
    }

    private struct Ready: Sendable {
        var writer: RawStreamWriter
        var tracker: HikeTracker
        var heights: ElevationProfile?
    }

    /// Repairs and replays what was saved, off the main thread: a day's hike is tens of thousands of fixes.
    @concurrent
    private static func prepare(
        _ recording: HikeRecording, hike: Hike, store: HikeStore
    ) async throws -> Ready {
        let writer = try store.writer(for: recording)
        let course = hike.course
        let heights = course.flatMap(hike.elevation(along:))
        var tracker = try store.tracker(
            of: recording, on: TrailGraph(hike: hike), along: course.map { $0.with(heights) })
        tracker.resume(at: Date.now.timeIntervalSince1970)
        return Ready(writer: writer, tracker: tracker, heights: heights)
    }

    private init(
        hike: Hike, recording: HikeRecording, _ ready: Ready, store: HikeStore
    ) {
        self.hike = hike
        self.recording = recording
        (tracker, writer, heights) = (ready.tracker, ready.writer, ready.heights)
        self.store = store
        guidance = Guidance(ready.tracker, on: hike, facing: nil, wantsWayBack: false, walksOn: false)
        ahead = ready.tracker.ahead
        sessionID = recording.id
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
            if around == nil, recording.hikeName == Self.noName, let place = found.place {
                recording.hikeName = "\(Self.noName) near \(place)"
                saveRecording()
            }
            around = found
            let events = tracker.lookOut(on: found.graph)
            guide()
            tell(events)
        }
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
    }

    /// Back at the start, or at the end of the walk, the hike isn't over yet.
    func walkOn() {
        (walksOn, wantsWayBack) = (true, false)
        guide()
    }

    /// Nothing counts until `goOn`, and the phone stops looking where the hiker is.
    func pause() {
        guard !isEnded, !recording.isPaused else { return }
        let now = Date.now.timeIntervalSince1970
        recording.pause(at: now)
        tracker.pause(at: now)
        stopLocating()
        // First the way here, so that being closed now loses none of it. On a full phone that fails, and then the break
        // is still worth saving.
        let isWritten = writer.flushAndWait()
        saveRecording()
        if !isWritten { saveProblem = Self.notSaving }
        guide()
    }

    func goOn() {
        guard !isEnded, recording.isPaused else { return }
        let now = Date.now.timeIntervalSince1970
        recording.goOn(at: now)
        tracker.goOn(at: now)
        saveRecording()
        locate()
        guide()
    }

    /// Too little to be worth keeping: most likely started by accident.
    var isTiny: Bool {
        let now = Date.now.timeIntervalSince1970
        return HikeRecording.isTiny(distance: tracker.end(at: now).distance, duration: recording.duration(at: now))
    }

    private func saveRecording() {
        do {
            try store.save(recording)
            isUnsaved = false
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
    @discardableResult
    func end() -> Bool {
        guard !isEnded else { return true }
        let end = tracker.end(at: Date.now.timeIntervalSince1970)
        var ended = recording
        ended.end(end)
        do {
            guard writer.flushAndWait() else { throw CocoaError(.fileWriteUnknown) }
            try store.save(ended)
        } catch {
            saveProblem = "This hike isn’t saved yet. Free some space on your \(ThisDevice.name), then try again."
            return false
        }
        recording = ended
        stop()
        isSaved = true
        return true
    }

    private func stop() {
        isEnded = true
        ticks?.cancel()
        compass.stop()
        stopLocating()
    }

    func flush() { writer.flush() }

    // MARK: Location

    private func begin() {
        guide()
        if !recording.isPaused { locate() }
        ticks = Task { [weak self] in
            while !Task.isCancelled {
                let tick = self.flatMap { $0.isWatched ? nil : ThisDevice.unseenTick } ?? ThisDevice.tick
                try? await Task.sleep(for: tick, tolerance: tick / 4)
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
        Announcer.prepare()
    }

    /// The compass only runs while someone looks at the screen.
    func watch(_ isSeen: Bool) {
        isWatched = isSeen
        guard isSeen, !isEnded else { return compass.stop() }
        // Nothing on the screen may be from while it was off.
        guide()
        compass.start { [weak self] in
            // Walking, GPS knows better which way the hiker goes.
            guard let self, !self.tracker.isWalking else { return }
            self.guide()
        }
    }

    private func stopLocating() {
        updates?.cancel()
        background?.invalidate()
        service?.invalidate()
        issue = nil
    }

    private func locate() {
        service = CLServiceSession(authorization: .whenInUse)
        // Keeps fixes coming with the screen off.
        background = CLBackgroundActivitySession()
        updates = Task { [weak self] in
            // The stream can end, for example when permission changes, so ask again until the hike ends.
            while !Task.isCancelled {
                do {
                    for try await update in CLLocationUpdate.liveUpdates(.fitness) {
                        guard !Task.isCancelled, let self else { return }
                        self.receive(update)
                    }
                } catch {}
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func receive(_ update: CLLocationUpdate) {
        issue = Issue(update)
        let wasBack = guidance.now == .back
        if let line = update.location.flatMap(Self.line) {
            if recording.takes(line.fix) {
                writer.append(line)
                let events = tracker.ingest(line.fix)
                let ahead = tracker.ahead
                if ahead != self.ahead { self.ahead = ahead }
                tell(events)
            }
            lookAround()
            // Also with a place too rough to follow the trail by.
            if let away = tooFarCheck?.distanceIfTooFar(line.fix) { farAway = away }
        }
        tracker.setStill(update.stationary)
        if mustGuide { guide() }
        // Led back to the start of a walk that goes on from there.
        if wantsWayBack, guidance.now == .back, !wasBack { announce(.backAtStart) }
    }

    /// With the screen off nobody reads it, and every warning works it out for itself. Then it is only kept in step.
    private var mustGuide: Bool {
        guard !isWatched, let every = ThisDevice.unseenTick else { return true }
        return Date.now.timeIntervalSince1970 - guidedAt >= Double(every.components.seconds)
    }

    private func tick() {
        let now = Date.now.timeIntervalSince1970
        tell(tracker.tick(at: now))
        reckon(at: now)
        renewWeather(at: now)
        lookOut(at: now)
        guard now - lastFlush >= Self.flushEvery else { return }
        lastFlush = now
        writer.flush()
        if isUnsaved { saveRecording() }
        saveProblem = writer.status.lastError == nil && !isUnsaved ? nil : Self.notSaving
    }

    private func guide() {
        guidedAt = Date.now.timeIntervalSince1970
        if !tracker.isBackAtStart, !tracker.isAtEnd { walksOn = false }
        facing = recording.isPaused ? nil : tracker.isWalking ? tracker.heading : compass.direction
        guidance = guidance(facing: facing)
        lookBack()
        reckon(at: Date.now.timeIntervalSince1970)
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

    /// From MadeGood's `LocationSource.line(for:)`. Core Location reports invalid values as negative
    /// numbers; they are left out.
    private static func line(for location: CLLocation) -> RawFormat.GPSLine? {
        guard location.horizontalAccuracy >= 0 else { return nil }
        func valid(_ value: Double) -> Double? { value >= 0 && value.isFinite ? value : nil }
        let hasAltitude = location.verticalAccuracy > 0
        return RawFormat.GPSLine(
            ts: location.timestamp.timeIntervalSince1970, lat: location.coordinate.latitude,
            lon: location.coordinate.longitude, alt: hasAltitude ? location.altitude : nil,
            hacc: location.horizontalAccuracy, vacc: hasAltitude ? location.verticalAccuracy : nil,
            spd: valid(location.speed), spdacc: valid(location.speedAccuracy), crs: valid(location.course),
            crsacc: valid(location.courseAccuracy))
    }

    // MARK: Warnings

    private func tell(_ events: [HikeTracker.Event]) {
        // Led back, the hiker has arrived.
        if events.contains(.backAtStart) { wantsWayBack = false }
        let now = warnings.toTell(events, by: tracker)
        guard !now.isEmpty else { return }
        guide()
        for event in now { announce(event) }
    }

    private func announce(_ event: HikeTracker.Event) {
        // The band says it all the same.
        guard WarningChoices.choice.value.wants(event) else { return }
        // Something else matters more now, such as the way back.
        if event == .offRoute, !guidance.now.isOffRoute { return }
        if event == .endOfRoute, guidance.now != .routeEnd { return }
        toldAt = Date.now.timeIntervalSince1970
        // Nobody knows which way a hiker faces when they read it.
        Announcer.announce(Warning(event, guidance(facing: nil), estimate, on: hike))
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
        Announcer.announce(Warning(next))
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

/// Which way the top of the phone points.
@MainActor
private final class Compass: NSObject, @preconcurrency CLLocationManagerDelegate {
    /// Degrees true. Nil when the phone can't tell.
    private(set) var direction: Double?
    private let manager = CLLocationManager()
    private var onTurn: (() -> Void)?

    func start(onTurn: @escaping () -> Void) {
        guard CLLocationManager.headingAvailable() else { return }
        self.onTurn = onTurn
        manager.delegate = self
        manager.headingFilter = 5
        manager.startUpdatingHeading()
    }

    func stop() {
        manager.stopUpdatingHeading()
        (direction, onTurn) = (nil, nil)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        // Near a car or a magnet it can be far out, and then says so.
        let isGood = (0...45).contains(heading.headingAccuracy) && heading.trueHeading >= 0
        direction = isGood ? heading.trueHeading : nil
        onTurn?()
    }
}
