import CoreLocation
import Foundation
import OSLog
import Observation
import TrailKit
import UserNotifications
import WaterKit

@MainActor @Observable
final class WatchModel {
    enum State {
        case opening
        case ready(OfflinePack)
        case failed(String)
    }

    /// What has to be asked or said before a hike starts.
    enum Ask: Identifiable {
        case tooFar(Hike), warned(Hike), permission(Hike)

        var hike: Hike {
            switch self {
            case .tooFar(let hike), .warned(let hike), .permission(let hike): hike
            }
        }
        var id: String {
            switch self {
            case .tooFar: "far"
            case .warned: "warned"
            case .permission: "permission"
            }
        }
    }

    private(set) var state = State.opening
    /// The hike being followed, or the one that has just been saved.
    private(set) var session: HikeSession?
    /// A hike that was never ended, from too long ago to go on without asking.
    var forgotten: HikeRecording?
    /// Why something could not be done, for an alert.
    var problem: String?
    var ask: Ask?
    /// The hike that is about to start, while the watch looks where the hiker is.
    private(set) var starting: Hike.ID?
    private var steps: Task<Void, Never>?

    private static let log = Logger(subsystem: "app.trailgood", category: "hike")

    let whereabouts = Whereabouts()
    let sender: HikeSender
    private let store: HikeStore
    private let workout = WristWorkout.shared

    init(root: URL = .applicationSupportDirectory.appending(path: "Hikes", directoryHint: .isDirectory)) {
        store = HikeStore(root: root)
        sender = HikeSender(store: store)
    }

    // MARK: Opening

    private var opened: Task<Void, Never>?

    /// Only once, however often it is asked for. After a crash during a workout watchOS asks twice at the same time, and
    /// the second time would find the hike that has just gone on, and close it.
    func open() async {
        let opened = opened ?? Task { await openTrails() }
        self.opened = opened
        await opened.value
    }

    private func openTrails() async {
        do {
            let pack = try await Self.openPack()
            await resumeUnfinished(in: pack)
            state = .ready(pack)
        } catch {
            state = .failed(error.localizedDescription)
        }
        Task {
            await settleWorkout()
            sender.start()
        }
        // Health can take its time, or never answer.
        Task {
            try? await Task.sleep(for: .seconds(20))
            sender.start()
        }
    }

    @concurrent
    private static func openPack() async throws -> OfflinePack {
        guard let folder = Bundle.main.resourceURL?.appending(path: "Trails", directoryHint: .isDirectory) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try OfflinePack.openTrails(in: folder)
    }

    /// Goes on with a hike that was cut off by a crash, a restart or an empty battery, as on the phone: by itself for an
    /// hour, and then only after asking.
    private func resumeUnfinished(in pack: OfflinePack) async {
        for unfinished in store.all() where unfinished.endedAt == nil {
            if session == nil, forgotten == nil, let hike = pack.hikes.first(where: { $0.id == unfinished.hikeID }) {
                if (try? await Self.isRecent(unfinished, in: store)) != true {
                    Self.log.notice("Asks about a hike that was never ended")
                    forgotten = unfinished
                    continue
                }
                await resume(unfinished, on: hike)
                if session != nil { continue }
            }
            close(unfinished)
        }
    }

    /// The workout goes on without the app. Takes it back for the hike it belongs to. The hike doesn't wait for that.
    private func settleWorkout() async {
        let start = await workout.recover()
        Self.log.notice("Workout to take back: \(start != nil)")
        if let session, !session.isEnded {
            await accompany(session)
        } else if forgotten == nil, let start {
            // Cut off between saving the hike and saving its workout.
            let ended = store.all().first { abs($0.startedAt - start) < 1 && $0.healthWorkout == nil }
            if let ended { await saveWorkout(of: ended) } else { workout.discard() }
        }
    }

    private func accompany(_ session: HikeSession) async {
        await workout.begin(session.recording)
        if session.recording.isPaused { workout.pause() } else { workout.goOn() }
    }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func isRecent(_ recording: HikeRecording, in store: HikeStore) async throws -> Bool {
        try store.isRecent(recording, at: Date.now.timeIntervalSince1970)
    }

    private func resume(_ recording: HikeRecording, on hike: Hike) async {
        do {
            session = try await HikeSession.resume(recording, hike: Self.tested(hike), store: store)
            Self.log.notice("The hike goes on")
        } catch {
            Self.log.error("The hike can't go on: \(error)")
            problem = "Couldn’t go on with your hike. \(error.localizedDescription)"
        }
    }

    /// For UI tests the signed ways around a closed part are closed too, as every real one has them. Where a hiker can
    /// still turn off before the closed part, nobody is told to turn around.
    private static func tested(_ hike: Hike) -> Hike {
        #if DEBUG
            guard UserDefaults.standard.bool(forKey: "withoutReroutes") else { return hike }
            var hike = hike
            for i in hike.sections.indices where hike.sections[i].kind == .reroute { hike.sections[i].kind = .closed }
            return hike
        #else
            return hike
        #endif
    }

    func goOn(with recording: HikeRecording) async {
        guard session == nil, case .ready(let pack) = state,
            let hike = pack.hikes.first(where: { $0.id == recording.hikeID })
        else { return }
        await resume(recording, on: hike)
        if let session { await accompany(session) }
    }

    /// Ends and saves a hike that does not go on.
    func finish(_ recording: HikeRecording) async {
        close(recording)
        if let closed = store.all().first(where: { $0.id == recording.id }) { await saveWorkout(of: closed) }
        sender.send()
    }

    private func close(_ recording: HikeRecording) {
        Self.log.notice("Closes a hike that was never ended")
        do {
            try store.close(recording)
        } catch {
            problem = "Couldn’t save your hike on \(recording.hikeName). \(error.localizedDescription)"
        }
    }

    // MARK: Starting

    /// Whether anything still has to be allowed before a hike can start.
    private func needsPermission() async -> Bool {
        if CLLocationManager().authorizationStatus == .notDetermined { return true }
        return await workout.hasToAsk()
    }

    /// One tap at the trailhead. Asks first where the phone does too.
    /// - Parameter isWarned: The hiker knows that something is closed.
    func start(_ hike: Hike, isWarned: Bool = false) {
        run(hike) { [self] in
            await whereabouts.look(for: hike)
            if Task.isCancelled { return }
            if whereabouts.isTooFar(from: hike) == true {
                ask = .tooFar(hike)
            } else if !isWarned, NoticeText(hike).asksFirst {
                ask = .warned(hike)
            } else if await needsPermission() {
                ask = .permission(hike)
            } else {
                await begin(hike)
            }
        }
    }

    /// After the hiker has said that watchOS may ask.
    func allowAndStart(_ hike: Hike) {
        run(hike) { [self] in
            if !Whereabouts.isAllowed { await whereabouts.look(for: hike, asking: true) }
            if Task.isCancelled { return }
            if whereabouts.isTooFar(from: hike) == true { return ask = .tooFar(hike) }
            await workout.ask()
            await begin(hike)
        }
    }

    /// The hiker has gone back.
    func cancelStart() { steps?.cancel() }

    private func run(_ hike: Hike, _ work: @escaping () async -> Void) {
        guard starting == nil else { return }
        starting = hike.id
        steps = Task {
            await work()
            starting = nil
        }
    }

    private func begin(_ hike: Hike) async {
        guard session == nil, !Task.isCancelled, hike.access.status != .closed else { return }
        do {
            let isThere = whereabouts.isTooFar(from: hike) == false
            let started = try await HikeSession.start(Self.tested(hike), isThere: isThere, store: store)
            session = started
            // Recording doesn't wait for it.
            await workout.begin(started.recording)
            // Then only a notification can reach a hiker who isn't looking.
            if !workout.isRunning {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            }
        } catch is CancellationError {
            // The hiker has gone back.
        } catch {
            problem = "Couldn’t start recording. \(error.localizedDescription)"
        }
    }

    // MARK: On the trail

    /// What is wrong with the hike under way, apart from what the face says.
    var problems: [String] { [session?.saveProblem].compactMap(\.self) }
    var healthProblem: String? { workout.problem }

    func pause() {
        session?.pause()
        workout.pause()
    }

    func goOn() {
        session?.goOn()
        workout.goOn()
    }

    /// Saves the hike first. Its workout comes after, and only then is it sent to the iPhone.
    func end() {
        guard let session, session.end() else { return }
        let recording = session.recording
        sender.hold(recording)
        Task {
            await saveWorkout(of: recording)
            sender.release(recording)
        }
    }

    private func saveWorkout(of recording: HikeRecording) async {
        guard workout.isRunning else { return }
        let track = (try? await Self.track(of: recording, in: store)) ?? []
        guard let id = await workout.finish(recording, track: track) else { return }
        var saved = recording
        saved.healthWorkout = id
        try? store.save(saved)
    }

    @concurrent
    private static func track(of recording: HikeRecording, in store: HikeStore) async throws -> [GPSFix] {
        try store.track(of: recording)
    }

    /// Ends the hike without keeping it.
    func discard() {
        guard let session else { return }
        do {
            try session.discard()
        } catch {
            problem = "Couldn’t delete the hike. \(error.localizedDescription)"
        }
        workout.discard()
        self.session = nil
    }

    /// The hiker has seen what was saved.
    func close() { session = nil }
}
