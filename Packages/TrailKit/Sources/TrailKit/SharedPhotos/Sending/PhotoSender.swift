import Foundation
import Synchronization

/// Where photos for other hikers go: the service of TrailGood, or a stand-in for tests. Signing in and deleting the account are at the
/// `RouteBox`, as it is one account for both.
public protocol SentPhotoBox: Sendable {
    /// - Parameter asked: The number of the text that the hiker has agreed to.
    func send(_ photo: PhotoForOthers, asked: Int, as session: String) async throws(SentPhotoProblem)
    func takeBack(_ id: PhotoForOthers.ID, as session: String) async throws(SentPhotoProblem)
    func standing(as session: String) async throws(SentPhotoProblem) -> PhotoStanding
}

public enum SentPhotoProblem: Error, Sendable, Hashable {
    case noConnection
    /// The service can't do it now, or nobody knows whether it did. Trying the same again does no harm.
    case notNow
    /// The session has ended.
    case signIn
    /// What the hiker has agreed to isn't what holds now.
    case ask
    case blocked, tooMany
    /// It doesn't take this, now or later.
    case refused
}

/// Sends the photos that the hiker has picked for others, one after the other, and takes them back. By the rules of `RoutePublisher`: it only
/// tries when it is asked to, and never during a hike.
public actor PhotoSender {
    private let sent: SentPhotos
    private let box: any SentPhotoBox
    private let safe: any SessionSafe
    /// What was begun last. It waits for the one before, and ends that too when it is stopped.
    private struct Step: Sendable {
        var stop: @Sendable () -> Void
        var end: @Sendable () async -> Void
    }
    private let last = Mutex<Step?>(nil)

    public init(sent: SentPhotos, box: any SentPhotoBox, safe: any SessionSafe) {
        (self.sent, self.box, self.safe) = (sent, box, safe)
    }

    /// One round after the other.
    ///
    /// - Parameters:
    ///   - asksHowTheyStand: It tells the service that this account has TrailGood open, so only when somebody looks at it, or still waits.
    ///   - mayConnect: Asked before each request. False during a hike.
    /// - Returns: Why something still waits, or isn't known. Nil otherwise.
    @discardableResult
    public func run(
        asksHowTheyStand: Bool = false, mayConnect: @escaping @Sendable () async -> Bool
    ) async -> SentPhotoProblem? {
        await next { await self.round(asksHowTheyStand, mayConnect) }
    }

    private nonisolated func next<Result: Sendable>(_ work: @escaping @Sendable () async -> Result) async -> Result {
        let task = last.withLock { last in
            let before = last
            let task = Task {
                await withTaskCancellationHandler {
                    await before?.end()
                } onCancel: {
                    before?.stop()
                }
                return await work()
            }
            last = Step(stop: { task.cancel() }, end: { _ = await task.value })
            return task
        }
        return await task.value
    }

    /// Stops at once, also in the middle of a request: a hike begins.
    public nonisolated func stop() { last.withLock(\.self)?.stop() }

    private func round(
        _ asksHowTheyStand: Bool, _ mayConnect: @Sendable () async -> Bool
    ) async -> SentPhotoProblem? {
        var problem: SentPhotoProblem?
        do {
            // First what is to go, as that also makes room for others.
            for entry in try sent.entries where entry.state == .takingBack { try await takeBack(entry.id, mayConnect) }
            for entry in try sent.entries where entry.state == .sending { try await send(entry.id, mayConnect) }
            if asksHowTheyStand, let session = safe.session {
                try await check(mayConnect)
                try sent.take(try await box.standing(as: session))
            }
        } catch let error as SentPhotoProblem { problem = error } catch is CancellationError { return nil } catch {
            // The file can't be read or changed now.
            problem = .notNow
        }
        // It has ended, and only the hiker can sign in again.
        if problem == .signIn { try? safe.keep(nil) }
        return Task.isCancelled ? nil : problem
    }

    /// Asked in the step itself, right before each request: a hike that begins before the step is known to `stop` can't stop it.
    private func check(_ mayConnect: @Sendable () async -> Bool) async throws {
        guard await mayConnect(), !Task.isCancelled else { throw CancellationError() }
    }

    private func send(_ id: PhotoForOthers.ID, _ mayConnect: @Sendable () async -> Bool) async throws {
        try await check(mayConnect)
        guard let session = safe.session else { throw SentPhotoProblem.signIn }
        // As it is now, not as it was when the round began.
        if let now = try sent.sendNow(id) {
            do throws(SentPhotoProblem) {
                try await box.send(now.photo, asked: now.asked, as: session)
                try? sent.became(id, .waiting)
            } catch {
                if error != .notNow { try sent.hasNotArrived(id, mayBeThere: now.mayBeThere) }
                switch error {
                case .refused: try sent.became(id, .notTaken(.other))
                // Each of the others is a large file that would go for nothing.
                case .tooMany: try sent.allStay(.tooMany)
                case .blocked: try sent.allStay(.blocked)
                case .ask: try sent.allStay(.ask)
                case .noConnection, .notNow, .signIn: throw error
                }
            }
        }
        if try sent.entries.contains(where: { $0.id == id && $0.state == .takingBack }) {
            try await takeBack(id, mayConnect)
        }
    }

    private func takeBack(_ id: PhotoForOthers.ID, _ mayConnect: @Sendable () async -> Bool) async throws {
        try await check(mayConnect)
        guard let session = safe.session else { throw SentPhotoProblem.signIn }
        do throws(SentPhotoProblem) { try await box.takeBack(id, as: session) } catch {
            // It isn't ours, so there is nothing to take back.
            if error != .refused { throw error }
        }
        try sent.isGone(id)
    }

    /// Deletes the account with `delete`, while nothing of this is on its way. What still waited to be sent isn't sent any more, whatever
    /// comes of it. Once it is deleted, nothing is known here either.
    public nonisolated func deleting<Value: Sendable>(
        _ delete: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        // Before its turn comes: a round that is under way looks at that right before it sends each photo.
        try sent.stopSending()
        return try await next { [sent] () async -> Result<Value, any Error> in
            do {
                let value = try await delete()
                try? sent.forgetAll()
                return .success(value)
            } catch { return .failure(error) }
        }.get()
    }
}
