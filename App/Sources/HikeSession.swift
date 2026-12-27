import CoreLocation
import Foundation
import Observation
import TrailKit
import UIKit
import UserNotifications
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
    /// `recording` has changed and could not be saved yet.
    private var isUnsaved = false
    private var updates: Task<Void, Never>?
    private var ticks: Task<Void, Never>?
    private var service: CLServiceSession?
    private var background: CLBackgroundActivitySession?
    private var lastFlush = Date.now.timeIntervalSince1970
    /// For a hike that has just started.
    private var tooFarCheck: TooFarCheck?

    /// - Parameter isThere: The hiker is known to be near enough to start.
    static func start(_ hike: Hike, isThere: Bool, store: HikeStore) async throws -> HikeSession {
        let recording = HikeRecording(hike: hike, startedAt: Date.now.timeIntervalSince1970)
        try store.save(recording)
        do {
            let (writer, tracker) = try await prepare(recording, hike: hike, store: store)
            // The hiker can have gone back meanwhile.
            try Task.checkCancellation()
            let session = HikeSession(hike: hike, recording: recording, tracker: tracker, writer: writer, store: store)
            session.tooFarCheck = TooFarCheck(hike: hike, startedAt: recording.startedAt, wasThere: isThere)
            session.begin()
            return session
        } catch {
            try? store.delete(recording)
            throw error
        }
    }

    static func resume(_ recording: HikeRecording, hike: Hike, store: HikeStore) async throws -> HikeSession {
        let (writer, tracker) = try await prepare(recording, hike: hike, store: store)
        let session = HikeSession(hike: hike, recording: recording, tracker: tracker, writer: writer, store: store)
        session.begin()
        return session
    }

    /// Repairs and replays what was saved, off the main thread: a day's hike is tens of thousands of fixes.
    @concurrent
    private static func prepare(
        _ recording: HikeRecording, hike: Hike, store: HikeStore
    ) async throws -> (RawStreamWriter, HikeTracker) {
        let writer = try store.writer(for: recording)
        var tracker = try store.tracker(of: recording, on: TrailGraph(hike: hike), along: hike.course)
        tracker.resume(at: Date.now.timeIntervalSince1970)
        return (writer, tracker)
    }

    private init(
        hike: Hike, recording: HikeRecording, tracker: HikeTracker, writer: RawStreamWriter, store: HikeStore
    ) {
        self.hike = hike
        self.recording = recording
        self.tracker = tracker
        self.writer = writer
        self.store = store
        guidance = Guidance(tracker, on: hike, facing: nil, wantsWayBack: false, walksOn: false)
        ahead = tracker.ahead
        sessionID = recording.id
    }

    // MARK: What the hiker does

    func lead(back: Bool) {
        wantsWayBack = back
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

    private static let notSaving = "Your hike isn’t being saved. Free some space on your iPhone."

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
        ended.endedAt = end.at
        ended.distance = end.distance
        do {
            guard writer.flushAndWait() else { throw CocoaError(.fileWriteUnknown) }
            try store.save(ended)
        } catch {
            saveProblem = "This hike isn’t saved yet. Free some space on your iPhone, then try again."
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
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    /// The compass only runs while someone looks at the screen.
    func watch(_ isSeen: Bool) {
        guard isSeen, !isEnded else { return compass.stop() }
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
            // Also with a place too rough to follow the trail by.
            if let away = tooFarCheck?.distanceIfTooFar(line.fix) { farAway = away }
        }
        tracker.setStill(update.stationary)
        guide()
        // Led back to the start of a walk that goes on from there.
        if wantsWayBack, guidance.now == .back, !wasBack { announce(.backAtStart) }
    }

    private func tick() {
        let now = Date.now.timeIntervalSince1970
        tell(tracker.tick(at: now))
        reckon(at: now)
        guard now - lastFlush >= Self.flushEvery else { return }
        lastFlush = now
        writer.flush()
        if isUnsaved { saveRecording() }
        saveProblem = writer.status.lastError == nil && !isUnsaved ? nil : Self.notSaving
    }

    private func guide() {
        if !tracker.isBackAtStart, !tracker.isAtEnd { walksOn = false }
        facing = recording.isPaused ? nil : tracker.isWalking ? tracker.heading : compass.direction
        guidance = guidance(facing: facing)
        reckon(at: Date.now.timeIntervalSince1970)
    }

    /// It gets later also while nothing else changes.
    private func reckon(at now: Double) {
        let isSame = goal == Goal(guidance)
        goal = Goal(guidance)
        let next = guidance.timeLeft.map {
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
        Guidance(tracker, on: hike, facing: facing, wantsWayBack: wantsWayBack, walksOn: walksOn)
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

    /// A vibration with the app open, a notification with the phone in a pocket.
    private func announce(_ event: HikeTracker.Event) {
        // Something else matters more now, such as the way back.
        if event == .offRoute, !guidance.now.isOffRoute { return }
        if event == .endOfRoute, guidance.now != .routeEnd { return }
        let isGoodNews = [.reachedTrail, .backOnTrail, .gpsBack, .backAtStart, .endOfRoute].contains(event)
        guard UIApplication.shared.applicationState != .active else {
            return UINotificationFeedbackGenerator().notificationOccurred(isGoodNews ? .success : .warning)
        }
        // Nobody knows which way a hiker faces when they read it.
        let guidance = guidance(facing: nil)
        let band = BandText(guidance, estimate)
        let content = UNMutableNotificationContent()
        switch (event, guidance.now) {
        case (.reachedTrail, _), (.backOnTrail, _), (.gpsBack, _): return
        case (.nearClosed, .closedAhead), (.offTrail, _), (.onClosed, _), (.driving, _), (.gpsLost, _),
            (.backAtStart, _),
            (.offRoute, _), (.endOfRoute, _):
            content.title = band.title
            content.body = band.line ?? hike.name
        case (.nearClosed, _):
            content.title = "Closed part nearby"
            content.body = BandText.nearby(guidance) ?? hike.name
        }
        content.sound = .default
        // A new warning replaces the last, but only one about a closed trail replaces another.
        let isClosure = event == .nearClosed || event == .onClosed
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: isClosure ? "closure" : "hike", content: content, trigger: nil))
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
