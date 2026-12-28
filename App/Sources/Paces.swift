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

    private let store: PaceStore
    private let hikes: HikeStore
    private var learning: Task<Void, Never>?
    private var changing: Task<Bool, Never>?
    /// How often it was read. Only the last reading counts, as an earlier one can end after it.
    private var readings = 0

    init(
        hikes: HikeStore,
        store: PaceStore = PaceStore(
            folder: URL.applicationSupportDirectory.appending(path: "Pace", directoryHint: .isDirectory))
    ) {
        (self.hikes, self.store) = (hikes, store)
        change { _, _ in }
    }

    /// Learns from what is new and forgets what was deleted. Call it whenever the hikes have changed. The first time every
    /// hike is read, so one after the other.
    func update() {
        let before = learning
        learning = Task(priority: .utility) {
            await before?.value
            // What didn't work is tried again with the next change.
            _ = await make { try $0.update(from: $1) }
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
    /// - Returns: False when it couldn't be saved. Then all is as before: say "That didn’t work. Try again."
    @discardableResult
    func set(byHand pace: Double?) async -> Bool { await change { store, _ in try store.set(byHand: pace) }.value }

    /// "Forget what it learned": nothing hiked until now counts again. The hikes stay, and what was set by hand does too.
    ///
    /// - Returns: False when it couldn't be done, such as on a full phone. Then nothing is forgotten, now or later: say "That
    ///   didn’t work. Try again."
    func forget() async -> Bool {
        let now = Date.now.timeIntervalSince1970
        return await change { store, _ in try store.forget(at: now) }.value
    }

    /// One after the other, so that the last one set is the one that is saved. None waits for the hikes to be read.
    @discardableResult
    private func change(_ change: @escaping Change) -> Task<Bool, Never> {
        let before = changing
        let task = Task {
            _ = await before?.value
            return await make(change)
        }
        changing = task
        return task
    }

    private typealias Change = @Sendable (PaceStore, HikeStore) throws -> Void

    /// - Returns: Whether it is saved.
    private func make(_ change: Change) async -> Bool {
        let isMade: Bool
        do {
            try await Self.make(change, in: store, hikes)
            isMade = true
        } catch {
            isMade = false
        }
        readings += 1
        let reading = readings
        // What can't be read now isn't the rule: what was known stays, and the watch keeps it too.
        guard let read = await Self.read(store), reading == readings else { return isMade }
        let isNew = !hasRead || read.pace != pace
        (pace, learned, hasRead) = (read.pace, read.learned, true)
        if isNew { onChange(pace) }
        return isMade
    }
    private var hasRead = false

    @concurrent
    private static func make(_ change: Change, in store: PaceStore, _ hikes: HikeStore) async throws {
        try change(store, hikes)
    }

    @concurrent
    private static func read(_ store: PaceStore) async -> (pace: PersonalPace, learned: PersonalPace)? {
        try? store.read()
    }
}
