import Foundation

/// Where finished hikes are saved as workouts: Apple Health, or a stand-in for tests. It only ever sees what TrailGood
/// saved there itself.
public protocol HealthLibrary: Sendable {
    /// The workouts that a hike was already saved as: one, or for a moment two, when the watch has saved it as well. That
    /// one may be among them or not, as Apple doesn't say whether the iPhone app gets to see it.
    func workouts(of hike: HikeRecording.ID) async throws -> [UUID]
    /// Saves all of it or nothing. Nil when it is saved, but can't be looked at while the phone is locked.
    func save(_ workout: HikeWorkout) async throws -> UUID?
    /// False when it isn't there, or not among what this app saved.
    func remove(_ workout: UUID) async throws -> Bool
}

/// Why nothing can be saved now, whatever the hike.
public enum HealthObstacle: Error {
    case notAllowed, locked
}

/// Puts finished hikes into Apple Health, each of them once. Every hike is safe in the app before this begins, and one
/// that can't be saved now is tried again the next time.
public actor HealthSaver {
    public struct Progress: Sendable, Equatable {
        public var done: Int
        /// Nothing until the first is done.
        public var all: Int

        public init(done: Int = 0, all: Int = 0) { (self.done, self.all) = (done, all) }
    }

    public struct Result: Sendable, Equatable {
        /// How many hikes are newly noted as saved.
        public var saved = 0
        /// How many are still waiting.
        public var left = 0
    }

    let store: HikeStore
    private let library: any HealthLibrary
    private var last: Task<Result, Never>?
    private var stops = 0

    public init(store: HikeStore, library: any HealthLibrary) {
        self.store = store
        self.library = library
    }

    /// Saves every hike that ended at `since` or later and isn't there yet. One round after the other: two at once
    /// could save the same hike twice.
    /// - Parameters:
    ///   - since: Nil when nothing is to be saved. What is left of deleted hikes is removed even then.
    ///   - onProgress: Told after each hike.
    public func saveWaiting(
        since: Double?, onProgress: @escaping @Sendable (Progress) async -> Void = { _ in }
    ) async -> Result {
        let (before, stops) = (last, stops)
        let round = Task {
            _ = await before?.value
            return await self.round(since: since, stops: stops, onProgress: onProgress)
        }
        last = round
        return await round.value
    }

    /// Nothing more is saved until asked again, except the hike that is being saved now.
    public func stop() { stops += 1 }

    /// False when it wasn't there.
    public func remove(_ workout: UUID) async throws -> Bool { try await library.remove(workout) }

    private func round(
        since: Double?, stops: Int, onProgress: @Sendable (Progress) async -> Void
    ) async -> Result {
        await removeLeftovers()
        guard let since else { return Result() }
        // Oldest first.
        let waiting = Array(
            store.all().filter {
                $0.healthWorkout == nil && $0.isForHealth && $0.endedAt ?? 0 >= since
                    // The one of the watch has the heart rate in it, so that is waited for.
                    && $0.workoutComesUntil ?? 0 <= Date.now.timeIntervalSince1970
            }.reversed())
        var result = Result()
        for (index, hike) in waiting.enumerated() {
            guard stops == self.stops else {
                result.left += waiting.count - index
                return result
            }
            do {
                if try await save(hike.id, stops: stops) { result.saved += 1 }
            } catch let error where error is HealthObstacle || error is CancellationError {
                result.left += waiting.count - index
                return result
            } catch {
                result.left += 1
            }
            await onProgress(Progress(done: index + 1, all: waiting.count))
        }
        return result
    }

    /// Removes what was saved of hikes that were deleted, or got another workout, before that could be noted: the phone
    /// was locked, or the app was closed.
    private func removeLeftovers() async {
        for id in store.unsettledInHealth {
            // One that is still there without a workout is saved like any other.
            let leftover = store.leftover(of: id)
            guard case .others(let kept) = leftover else { continue }
            do {
                for workout in try await library.workouts(of: id) where workout != kept {
                    _ = try await library.remove(workout)
                }
                try store.settleInHealth(id, without: leftover)
            } catch {
                // The next round tries again.
            }
        }
    }

    /// Not on the actor, so that `stop` gets through meanwhile: a day's hike takes a while.
    @concurrent
    private static func workout(of hike: HikeRecording, in store: HikeStore) async throws -> HikeWorkout? {
        try store.workout(of: hike)
    }

    /// False when there is nothing to save any more. Throws when it has to be tried again.
    private func save(_ id: HikeRecording.ID, stops: Int) async throws -> Bool {
        // It can have been deleted since the round began, or have come from the watch with its own workout.
        guard let hike = try store.startSavingInHealth(id) else { return false }
        // Of a copy that the one from the watch has replaced. First, as Health keeps only one with the same name.
        if let stale = hike.staleWorkout { _ = try await library.remove(stale) }
        // The app can have been closed after saving it there and before noting that here.
        var workout = try await library.workouts(of: id).first { $0 != hike.staleWorkout }
        if workout == nil {
            let new = try await Self.workout(of: hike, in: store)
            // All of that took time.
            guard stops == self.stops else { throw CancellationError() }
            guard let new, let now = store.saved(id), now.healthWorkout == nil else {
                // There is none of it, as was just seen.
                try? store.settleInHealth(id)
                return false
            }
            workout = try await library.save(new)
        }
        // It is there, and the next round finds it.
        guard let workout else { throw HealthObstacle.locked }
        if try store.note(healthWorkout: workout, of: id) { return true }
        // Deleted meanwhile, by someone who couldn't be asked about Apple Health yet, or the watch has saved it too.
        _ = try await library.remove(workout)
        try? store.settleInHealth(id)
        return false
    }
}
