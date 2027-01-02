import CoreLocation
import HealthKit
import OSLog
import Observation
import TrailKit
import WaterKit

/// The hike as a workout. It keeps the app running and lets it tap the wrist with the screen off, and saves the hike in
/// Apple Health with its route, and with the heart rate and distance that the watch measures by itself. It also tells the
/// heart rate, and keeps none. After MadeGood's `WorkoutSource`.
@MainActor @Observable
final class WristWorkout: NSObject {
    static let shared = WristWorkout()

    /// What the hiker is missing.
    enum Problem {
        case notAllowed, stopped, noAnswer

        /// - Parameter mayNotify: Notifications can still warn with the screen off.
        func text(mayNotify: Bool) -> String {
            switch (self, mayNotify) {
            case (.notAllowed, true):
                "Your watch won’t save this hike in Apple Health, and warnings can come late with the screen off. Allow TrailGood in the Health settings."
            case (.notAllowed, false):
                "Your watch won’t save this hike in Apple Health, and can’t warn you with the screen off. Allow TrailGood in the Health settings, or its notifications."
            case (.stopped, true):
                "The workout has stopped, as when another app starts one. Warnings can come late with the screen off."
            case (.stopped, false):
                "The workout has stopped, as when another app starts one. TrailGood can’t warn you with the screen off, as its notifications are off."
            case (.noAnswer, true):
                "Apple Health isn’t answering. Your watch may not save this hike there, and warnings can come late with the screen off."
            case (.noAnswer, false):
                "Apple Health isn’t answering. Your watch may not save this hike there. TrailGood can’t warn you with the screen off, as its notifications are off."
            }
        }
    }
    /// Nil when all is well.
    private(set) var problem: Problem?
    var isRunning: Bool { session != nil }

    private static let saved: Set<HKSampleType> = [.workoutType(), HKSeriesType.workoutRoute()]
    /// Health only puts into the workout what the app may read. TrailGood itself reads nothing but the heart rate during the
    /// hike, to show it.
    private static let kept: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning)]
    private nonisolated static let log = Logger(subsystem: "app.trailgood", category: "workout")

    private let store = HKHealthStore()
    /// What the hiker has allowed. Health says so on the spot or, when it hangs, not for minutes, and whoever asks stands still
    /// until then. So it is asked on a thread of its own, and never on the main one: the whole app would hang with it.
    private let mayShare: @Sendable (HKSampleType) -> Bool
    private nonisolated static let desk = DispatchQueue(label: "app.trailgood.health")
    /// Gets each heart rate that is measured during the hike, every few seconds. Never when there is none, or when it may not be
    /// read: Apple doesn't tell which of these it is.
    @ObservationIgnored var onHeart: ((HeartRate, HikeRecording.ID) -> Void)?
    /// The hike that the workout is of. The next one can begin while Health still has this one. Nil for one taken back, until it is
    /// known.
    private(set) var hike: HikeRecording.ID?
    /// Of which hike one that was taken back is, as noted when it began.
    private var noted: HikeRecording.ID?
    /// How many beginnings wait for Health right now.
    private var beginnings = 0
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    private static var isAvailable: Bool {
        #if DEBUG
            // For UI tests of a watch without it.
            if UserDefaults.standard.bool(forKey: "withoutHealth") { return false }
        #endif
        return HKHealthStore.isHealthDataAvailable()
    }

    /// What Health still has from before the app stopped.
    private let last: () async -> HKWorkoutSession?

    /// Both are for tests, instead of Health.
    init(mayShare: (@Sendable (HKSampleType) -> Bool)? = nil, last: (() async -> HKWorkoutSession?)? = nil) {
        self.last = last ?? { [store] in try? await store.recoverActiveWorkoutSession() }
        self.mayShare =
            mayShare ?? { [store] type in
                #if DEBUG
                    // For UI tests of a Health that hangs.
                    if UserDefaults.standard.bool(forKey: "healthHangs") { Thread.sleep(forTimeInterval: 600) }
                #endif
                return store.authorizationStatus(for: type) == .sharingAuthorized
            }
    }

    private func isAllowed(_ type: HKSampleType = .workoutType()) async -> Bool {
        await withCheckedContinuation { next in
            Self.desk.async { [mayShare] in next.resume(returning: mayShare(type)) }
        }
    }

    /// Whether the hiker still has to be asked.
    func hasToAsk() async -> Bool {
        guard Self.isAvailable else { return false }
        // Nobody stands at the trailhead until Health says something. If it doesn't, it is asked before the next hike.
        let status = await soon(.seconds(5)) { [store] in
            try? await store.statusForAuthorizationRequest(toShare: Self.saved, read: Self.kept)
        }
        return (status ?? nil) == .shouldRequest
    }

    func ask() async {
        guard await hasToAsk() else { return }
        try? await store.requestAuthorization(toShare: Self.saved, read: Self.kept)
    }

    /// Without it the hike is still recorded and guided.
    /// - Parameter latest: The hike as it is once Health has answered. Nil when it is over by then.
    func begin(_ latest: () -> HikeRecording?) async {
        guard Self.isAvailable else { return problem = .notAllowed }
        beginnings += 1
        // The one that runs was allowed.
        let isAllowed = if session == nil { await isAllowed() } else { true }
        beginnings -= 1
        guard let recording = latest() else {
            // The next hike can be waiting too.
            if problem == .noAnswer, beginnings == 0 { problem = nil }
            return
        }
        // Another call can have been quicker.
        guard session == nil else {
            // One that was taken back is of the hike that began with it.
            if isOf(recording) { hike = recording.id }
            return
        }
        guard isAllowed else { return problem = .notAllowed }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .hiking
        configuration.locationType = .outdoor
        var begun: HKWorkoutSession?
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            begun = session
            let builder = take(session, of: recording.id)
            // In the past for a hike that goes on after an empty battery.
            let date = Date(timeIntervalSince1970: recording.startedAt)
            session.startActivity(with: date)
            Self.note(recording)
            ActionButton.leadsBack(true)
            try await builder.beginCollection(at: date)
            let breaks = Self.breaks(of: recording)
            if !breaks.isEmpty { try await builder.addWorkoutEvents(breaks) }
        } catch {
            Self.log.error("No workout: \(error.localizedDescription, privacy: .public)")
            // Its hike can be over by now, which has ended it, and this be the workout of the next one.
            guard session === begun else { return }
            begun?.end()
            if begun != nil { ActionButton.leadsBack(false) }
            (session, builder, hike, problem) = (nil, nil, nil, .notAllowed)
        }
    }

    /// The hike goes on without it for now.
    func isLate() { if session == nil { problem = .noAnswer } }

    private var startedAt: Double? { (builder?.startDate ?? session?.startDate)?.timeIntervalSince1970 }

    private static func breaks(of recording: HikeRecording) -> [HKWorkoutEvent] {
        (recording.pauses ?? []).flatMap { pause in
            [(HKWorkoutEventType.pause, pause.from), (.resume, pause.to)].compactMap { type, at in
                at.map {
                    HKWorkoutEvent(
                        type: type, dateInterval: DateInterval(start: Date(timeIntervalSince1970: $0), duration: 0),
                        metadata: nil)
                }
            }
        }
    }

    /// Takes back the workout that went on when the app stopped. Nil when there is none.
    /// - Returns: When it started, Unix seconds.
    func recover() async -> Double? {
        guard session == nil, Self.isAvailable, await isAllowed(),
            let found = await last(), found.state != .ended,
            // Another hike can have started while Health was looking for very long. That has ended this one.
            session == nil
        else { return nil }
        take(found, of: nil)
        ActionButton.leadsBack(true)
        // Nobody could tell what it is of.
        guard let startedAt else {
            discard(nil)
            return nil
        }
        noted = Self.noted(at: startedAt)
        return startedAt
    }

    /// Whether the workout that runs is of this hike. For one that was taken back that was noted when it began. An older version of
    /// the app didn't do that: then it is of the hike that began with it.
    func isOf(_ recording: HikeRecording) -> Bool {
        guard session != nil else { return false }
        if let hike = hike ?? noted { return hike == recording.id }
        return startedAt.map { abs($0 - recording.startedAt) < 1 } ?? false
    }

    // Health gives a workout back without what it was begun for, and another hike can have begun on the iPhone in the same second.
    private static let note = "workoutHike"
    static func note(_ recording: HikeRecording, in defaults: UserDefaults = .standard) {
        defaults.set(["hike": recording.id.uuidString, "startedAt": recording.startedAt], forKey: note)
    }
    static func noted(at startedAt: Double, in defaults: UserDefaults = .standard) -> HikeRecording.ID? {
        guard let last = defaults.dictionary(forKey: note), let hike = last["hike"] as? String,
            let began = last["startedAt"] as? Double, abs(began - startedAt) < 1
        else { return nil }
        return UUID(uuidString: hike)
    }

    @discardableResult
    private func take(_ session: HKWorkoutSession, of hike: HikeRecording.ID?) -> HKLiveWorkoutBuilder {
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(
            healthStore: store, workoutConfiguration: session.workoutConfiguration)
        session.delegate = self
        builder.delegate = self
        (self.session, self.builder, self.hike, noted, problem) = (session, builder, hike, nil, nil)
        return builder
    }

    // Health takes it for an error to pause what is paused, or to go on with what runs.
    func pause() { if session?.state == .running { session?.pause() } }
    func goOn() { if session?.state == .paused { session?.resume() } }

    /// Ends the workout and saves it with the way the hiker went.
    /// - Returns: The workout in Health. Nil when it isn't there, or Health doesn't tell, as on a locked watch, and when the one
    /// that runs is of another hike.
    func finish(_ recording: HikeRecording, track: [GPSFix]) async -> UUID? {
        guard isOf(recording), let session, let builder else { return nil }
        (self.session, self.builder, hike) = (nil, nil, nil)
        // Not at the end: the next hike can begin before that.
        ActionButton.leadsBack(false)
        let end = Date(timeIntervalSince1970: recording.endedAt ?? Date.now.timeIntervalSince1970)
        session.stopActivity(with: end)
        let saving = Task { await save(recording, until: end, track: track, by: builder) }
        // Until then the app keeps running with the wrist down, but not for a Health that hangs. It can still save it after that.
        _ = await soon(.seconds(60)) { await saving.value }
        session.end()
        return await saving.value
    }

    private func save(
        _ recording: HikeRecording, until end: Date, track: [GPSFix], by builder: HKLiveWorkoutBuilder
    ) async -> UUID? {
        do {
            try await builder.endCollection(at: end)
            // Health keeps only one with the same name, whichever device saves it: the one with the greater version.
            try await builder.addMetadata([
                HKMetadataKeySyncIdentifier: recording.id.uuidString,
                HKMetadataKeySyncVersion: Self.version(of: recording),
            ])
            guard let workout = try await builder.finishWorkout() else { return nil }
            // The workout is there, whatever becomes of its route.
            _ = await soon(.seconds(30)) { await self.save(track, in: workout) }
            return workout.uuid
        } catch {
            Self.log.error("Workout not saved: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// A hike can go on after it was over, and be saved again. Then the longer one has to replace the first.
    static func version(of recording: HikeRecording) -> Int {
        max(1, Int((recording.endedAt ?? recording.startedAt) - recording.startedAt))
    }

    /// What a hike was already saved as, if anything. Health shows an app what it saved itself. Throws while Health can't
    /// tell, as on a locked watch.
    func saved(as hike: HikeRecording.ID) async throws -> UUID? {
        guard Self.isAvailable, await isAllowed() else { return nil }
        let ours = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [hike.uuidString])
        return try await HKSampleQueryDescriptor(predicates: [.workout(ours)], sortDescriptors: [], limit: 1)
            .result(for: store).first?.uuid
    }

    /// The hike is saved without it too, so a route that fails is no reason to lose the workout.
    private func save(_ track: [GPSFix], in workout: HKWorkout) async {
        guard !track.isEmpty, await isAllowed(HKSeriesType.workoutRoute()) else { return }
        let route = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        do {
            for start in stride(from: 0, to: track.count, by: 500) {
                try await route.insertRouteData(track[start..<min(start + 500, track.count)].map(CLLocation.init))
            }
            try await route.finishRoute(with: workout, metadata: nil)
        } catch {
            Self.log.error("Route not saved: \(error.localizedDescription, privacy: .public)")
            route.discard()
        }
    }

    /// Ends it without saving anything. The workout of another hike goes on.
    /// - Parameter recording: Nil for the one that runs, whatever it is of.
    func discard(_ recording: HikeRecording?) {
        guard recording.map(isOf) ?? true else { return }
        if session != nil { ActionButton.leadsBack(false) }
        session?.end()
        builder?.discardWorkout()
        (session, builder, hike) = (nil, nil, nil)
    }

    private func hasEnded(_ ended: HKWorkoutSession) {
        guard ended === session else { return }
        ActionButton.leadsBack(false)
        // The hike goes on by itself, as without Health.
        (session, builder, hike, problem) = (nil, nil, nil, .stopped)
    }
}

extension WristWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ session: HKWorkoutSession, didChangeTo state: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date
    ) {
        Self.log.notice("Workout from state \(from.rawValue) to \(state.rawValue)")
        if state == .ended { Task { @MainActor in hasEnded(session) } }
    }

    nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: any Error) {
        Self.log.error("Workout failed: \(error.localizedDescription, privacy: .public)")
        // Not every error ends it.
        if session.state == .ended { Task { @MainActor in hasEnded(session) } }
    }
}

extension WristWorkout: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ builder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let type = HKQuantityType(.heartRate)
        guard types.contains(type), let statistics = builder.statistics(for: type),
            let beats = statistics.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())),
            let at = statistics.mostRecentQuantityDateInterval()?.end.timeIntervalSince1970
        else { return }
        Task { @MainActor in
            // One can still come from a workout that is over.
            if builder === self.builder, let hike { onHeart?(HeartRate(beats: beats, at: at), hike) }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ builder: HKLiveWorkoutBuilder) {}
}

extension CLLocation {
    fileprivate convenience init(_ fix: GPSFix) {
        self.init(
            coordinate: CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude),
            altitude: fix.altitude ?? 0, horizontalAccuracy: fix.horizontalAccuracy ?? -1,
            verticalAccuracy: fix.altitude == nil ? -1 : fix.verticalAccuracy ?? -1, course: fix.course ?? -1,
            courseAccuracy: fix.courseAccuracy ?? -1, speed: fix.speed ?? -1, speedAccuracy: fix.speedAccuracy ?? -1,
            timestamp: Date(timeIntervalSince1970: fix.t))
    }
}

/// What `work` finds, if it does so in time. It can go on after that, as not everything can be called off.
func soon<Found: Sendable>(_ most: Duration, _ work: @escaping @Sendable () async -> Found) async -> Found? {
    let (answers, answer) = AsyncStream.makeStream(of: Found?.self)
    let search = Task { answer.yield(await work()) }
    let clock = Task {
        try? await Task.sleep(for: most)
        answer.yield(nil)
    }
    defer {
        search.cancel()
        clock.cancel()
    }
    for await first in answers { return first }
    return nil
}
