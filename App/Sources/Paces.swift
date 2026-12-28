import Foundation
import Observation
import TrailKit

/// How fast the hiker usually is, kept in step with the saved hikes. Nothing of it leaves the iPhone but for the watch, and
/// it only comes from the hikes saved here, never from Apple Health.
@MainActor @Observable
final class Paces {
    /// For the next hike: the one set by hand, or what was learned, or the rule.
    private(set) var pace = PersonalPace.rule
    /// What was learned, also while another one is set by hand.
    private(set) var learned = PersonalPace.rule
    /// It has changed, or was read for the first time.
    @ObservationIgnored var onChange: (PersonalPace) -> Void = { _ in }

    private let store = PaceStore(
        folder: URL.applicationSupportDirectory.appending(path: "Pace", directoryHint: .isDirectory))
    private let hikes: HikeStore
    private var learning: Task<Void, Never>?
    private var changing: Task<Void, Never>?
    /// How often it was read. Only the last reading counts, as an earlier one can end after it.
    private var readings = 0

    init(hikes: HikeStore) {
        self.hikes = hikes
        change { _, _ in }
    }

    /// Learns from what is new and forgets what was deleted. Call it whenever the hikes have changed. The first time every
    /// hike is read, so one after the other.
    func update() {
        let before = learning
        learning = Task(priority: .utility) {
            await before?.value
            await make { try $0.update(from: $1) }
        }
    }

    /// What the app has learned from a finished hike, once it has. Nil when it can't say, or when that was forgotten.
    func lesson(of hike: HikeRecording.ID) async -> PaceLesson? {
        await learning?.value
        return await Self.lesson(of: hike, in: store)
    }

    @concurrent
    private static func lesson(of hike: HikeRecording.ID, in store: PaceStore) async -> PaceLesson? {
        store.lesson(of: hike)
    }

    /// - Parameter pace: On level ground, s for each metre, within `PersonalPace.settable`. Nil is automatic again.
    func set(byHand pace: Double?) { change { store, _ in try store.set(byHand: pace) } }

    /// "Forget what it learned": nothing hiked until now counts again. The hikes stay, and what was set by hand does too.
    func forget() {
        let now = Date.now.timeIntervalSince1970
        change { store, _ in try store.forget(at: now) }
    }

    /// One after the other, so that the last one set is the one that is saved. None waits for the hikes to be read.
    private func change(_ change: @escaping Change) {
        let before = changing
        changing = Task {
            await before?.value
            await make(change)
        }
    }

    private typealias Change = @Sendable (PaceStore, HikeStore) throws -> Void

    private func make(_ change: Change) async {
        // What can't be saved now, such as on a full phone, is tried again with the next change.
        try? await Self.make(change, in: store, hikes)
        readings += 1
        let reading = readings
        let read = await Self.read(store)
        guard reading == readings else { return }
        let isNew = !hasRead || read.pace != pace
        (pace, learned, hasRead) = (read.pace, read.learned, true)
        if isNew { onChange(pace) }
    }
    private var hasRead = false

    @concurrent
    private static func make(_ change: Change, in store: PaceStore, _ hikes: HikeStore) async throws {
        try change(store, hikes)
    }

    @concurrent
    private static func read(_ store: PaceStore) async -> (pace: PersonalPace, learned: PersonalPace) {
        (store.pace, store.learned)
    }
}
