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
    private(set) var issue: Issue?
    private(set) var isEnded = false
    /// How far away the trail was, m, if the hike was started without knowing that this is too far.
    var farAway: Double?
    /// Set when fixes are not reaching storage, such as when the phone is full.
    private(set) var saveProblem: String?

    nonisolated var id: UUID { sessionID }
    private nonisolated let sessionID: UUID
    private let store: HikeStore
    private let writer: RawStreamWriter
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
            session.tooFarCheck = TooFarCheck(
                hike: hike, startedAt: recording.startedAt, wasThere: isThere)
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
        var tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: recording.startedAt)
        for fix in try store.fixes(of: recording) { tracker.ingest(fix) }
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
        sessionID = recording.id
    }

    /// Ends the hike and deletes what was recorded.
    func discard() throws {
        stop()
        writer.flushAndWait()
        try store.delete(recording)
    }

    /// Ends and saves the hike. False if it could not be saved: it stays open so nothing is lost.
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
        return true
    }

    private func stop() {
        isEnded = true
        updates?.cancel()
        ticks?.cancel()
        background?.invalidate()
        service?.invalidate()
    }

    func flush() { writer.flush() }

    // MARK: Location

    private func begin() {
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
        ticks = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    private func receive(_ update: CLLocationUpdate) {
        issue = Issue(update)
        if let line = update.location.flatMap(Self.line) {
            writer.append(line)
            announce(tracker.ingest(line.fix))
            // Also with a place too rough to follow the trail by.
            if let away = tooFarCheck?.distanceIfTooFar(line.fix) { farAway = away }
        }
        tracker.setStill(update.stationary)
    }

    private func tick() {
        let now = Date.now.timeIntervalSince1970
        announce(tracker.tick(at: now))
        guard now - lastFlush >= Self.flushEvery else { return }
        lastFlush = now
        writer.flush()
        saveProblem =
            writer.status.lastError == nil ? nil : "Your hike isn’t being saved. Free some space on your iPhone."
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

    /// A vibration with the app open, a notification with the phone in a pocket.
    private func announce(_ events: [HikeTracker.Event]) {
        for event in events {
            let warning: String? =
                switch event {
                case .offTrail: "You’ve left the trail"
                case .gpsLost: "GPS signal lost"
                case .nearClosed: "Closed trail nearby"
                case .onClosed: "This part is closed"
                case .driving: "Still hiking?"
                case .reachedTrail, .backOnTrail, .gpsBack: nil
                }
            guard UIApplication.shared.applicationState != .active else {
                UINotificationFeedbackGenerator().notificationOccurred(warning == nil ? .success : .warning)
                continue
            }
            guard let warning else { continue }
            let content = UNMutableNotificationContent()
            content.title = warning
            content.body =
                switch event {
                case .offTrail, .onClosed: FollowText.status(of: tracker).detail ?? hike.name
                case .driving: "You seem to be driving, so this isn’t counted. End your hike to save it."
                default: hike.name
                }
            content.sound = .default
            // A new warning replaces the last, but only one about a closed trail replaces another.
            let isClosure = event == .nearClosed || event == .onClosed
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: isClosure ? "closure" : "hike", content: content, trigger: nil))
        }
    }
}
