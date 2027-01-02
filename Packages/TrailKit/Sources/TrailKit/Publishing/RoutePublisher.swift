import CryptoKit
import Foundation
import Synchronization

/// Where routes are published: the service of TrailGood, or a stand-in for tests.
public protocol RouteBox: Sendable {
    /// All published routes, the same for everybody.
    func list() async throws(RouteBoxProblem) -> Data
    /// - Returns: The session, with which the service knows the same account again.
    func signIn(_ proof: SignInProof) async throws(RouteBoxProblem) -> String
    func publish(_ route: PublishedRoute, as session: String) async throws(RouteBoxProblem)
    func takeBack(_ id: PublishedRoute.ID, as session: String) async throws(RouteBoxProblem)
    func standing(as session: String) async throws(RouteBoxProblem) -> Standing
    func report(_ id: PublishedRoute.ID, for reason: String) async throws(RouteBoxProblem)
    /// - Returns: Whether Apple has ended the sign-in too.
    func deleteAccount(_ proof: SignInProof) async throws(RouteBoxProblem) -> Bool
}

public enum RouteBoxProblem: Error, Sendable, Hashable {
    case noConnection
    /// The service can't do it now, or nobody knows whether it did. Trying the same again does no harm.
    case notNow
    /// A hike has begun. What was on its way may have arrived or not.
    case stopped
    /// The session has ended, or the sign-in wasn't good.
    case signIn
    case blocked, tooMany
    /// It doesn't take this, now or later.
    case refused
}

/// What Apple gives for one sign-in. It is used at once and never stored.
public struct SignInProof: Sendable {
    /// Made here by chance. Apple gets its hash, and the service sees by both that the token was made for this.
    public struct Nonce: Sendable {
        public let value: String
        public var hash: String { SHA256.hash(data: Data(value.utf8)).hex }
        public init() { value = SymmetricKey(size: .bits256).withUnsafeBytes { $0.hex } }
    }

    public var token: String
    public var nonce: String
    /// For ending the sign-in, and only sent for that.
    public var code: String
    /// Whose it is: the same each time for the same Apple Account, and only ever known on this iPhone. It is made of what Apple calls it.
    public let account: String

    public init(token: String, nonce: Nonce, code: String, user: String) {
        (self.token, self.nonce, self.code) = (token, nonce.value, code)
        account = SHA256.hash(data: Data(user.utf8)).hex
    }
}

/// With which the service knows an account again.
public struct AccountSession: Sendable, Equatable {
    public var key: String
    /// As in `SignInProof`. Nil for a session from before that was kept.
    public var account: String?

    public init(key: String, account: String?) { (self.key, self.account) = (key, account) }
}

/// Where the session is kept: the keychain, or a stand-in for tests.
public protocol SessionSafe: Sendable {
    var session: AccountSession? { get }
    func keep(_ session: AccountSession?) throws
}

/// Sends what the hiker offers, takes back and reports, and gets what others have published. Like `HikeSender` it only tries when it is
/// asked to, and never during a hike.
public actor RoutePublisher {
    private let mine: OfferedRoutes
    private let shelf: RouteShelf
    private let box: any RouteBox
    private let safe: any SessionSafe
    /// What was begun last. It waits for the one before, and ends that too when it is stopped.
    private struct Step: Sendable {
        var stop: @Sendable () -> Void
        var end: @Sendable () async -> Void
    }
    private let last = Mutex<Step?>(nil)

    /// What a round is for, besides what waits.
    public struct Wish: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// What became of the hiker's own ones. It tells the service that this account has TrailGood open, so only when somebody looks at it,
        /// or still waits.
        public static let standing = Wish(rawValue: 1)
        /// The routes of others, if the list is a day old.
        public static let others = Wish(rawValue: 2)
    }

    public init(mine: OfferedRoutes, shelf: RouteShelf, box: any RouteBox, safe: any SessionSafe) {
        (self.mine, self.shelf, self.box, self.safe) = (mine, shelf, box, safe)
    }

    /// One round after the other.
    ///
    /// - Parameter mayConnect: Asked before each request. False during a hike.
    /// - Returns: Why something of the hiker's own still waits, or isn't known. Nil otherwise.
    @discardableResult
    public func run(
        _ wish: Wish = [], mayConnect: @escaping @Sendable () async -> Bool
    ) async -> RouteBoxProblem? {
        await next { await self.round(wish, mayConnect) }
    }

    /// Everything that connects goes through here: one after the other, and all of it can be stopped.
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

    private func round(_ wish: Wish, _ mayConnect: @Sendable () async -> Bool) async -> RouteBoxProblem? {
        var problem: RouteBoxProblem?
        do {
            try await send(mayConnect)
            if wish.contains(.standing), let session = safe.session {
                try await check(mayConnect)
                let standing = try await box.standing(as: session.key)
                // As when it was taken back on another iPhone. The list here can still have it.
                try shelf.leaveOut(mine.missing(in: standing, of: session.account))
                try mine.take(standing, of: session.account)
            }
        } catch let error as RouteBoxProblem { problem = error } catch is CancellationError { return nil } catch {
            // The file can't be read or changed now.
            problem = .notNow
        }
        // It has ended, and only the hiker can sign in again.
        if problem == .signIn { try? safe.keep(nil) }
        if problem != .noConnection, wish.contains(.others), shelf.isOld(), await mayConnect(), !Task.isCancelled {
            // Nobody waits for it, and the old one is still good.
            if let list = try? await box.list(), !Task.isCancelled { try? shelf.take(list) }
        }
        return Task.isCancelled ? nil : problem
    }

    private func check(_ mayConnect: @Sendable () async -> Bool) async throws {
        guard await Self.isFree(mayConnect) else { throw CancellationError() }
    }

    /// Asked in the step itself, right before each request: a hike that begins before the step is known to `stop` can't stop it.
    private static func isFree(_ mayConnect: @Sendable () async -> Bool) async -> Bool {
        await mayConnect() && !Task.isCancelled
    }

    private func publish(_ id: PublishedRoute.ID, as session: AccountSession) async throws {
        // Without that nobody could tell later with which account to take it back.
        guard let account = session.account else { throw RouteBoxProblem.signIn }
        // As it is now, not as it was when the round began.
        guard let now = try mine.sendNow(id, as: account), let route = now.published else { return }
        do throws(RouteBoxProblem) {
            try await box.publish(route, as: session.key)
            try? mine.became(id, .waiting)
        } catch {
            if [.noConnection, .signIn].contains(error), !now.mayBeThere { try mine.isNotThere(id) }
            switch error {
            case .tooMany: try mine.became(id, .notTaken(.tooMany))
            case .blocked: try mine.became(id, .notTaken(.blocked))
            case .refused: try mine.became(id, .notTaken(.other))
            case .noConnection, .notNow, .stopped, .signIn: throw error
            }
        }
    }

    private func send(_ mayConnect: @Sendable () async -> Bool) async throws {
        for report in try mine.reports {
            try await check(mayConnect)
            do throws(RouteBoxProblem) { try await box.report(report.id, for: report.reason) } catch {
                // Not one that the service will ever take.
                if error != .refused { throw error }
            }
            try mine.hasLeft(report)
        }
        // Of one that was sent with another account the service would say that it isn't theirs.
        for entry in try mine.entries where entry.isWaiting && !entry.isOfAnother(than: safe.session?.account) {
            try await check(mayConnect)
            guard let session = safe.session else { throw RouteBoxProblem.signIn }
            if entry.state == .sending { try await publish(entry.id, as: session) }
            guard try mine.entries.contains(where: { $0.id == entry.id && $0.state == .takingBack }) else { continue }
            try await check(mayConnect)
            do throws(RouteBoxProblem) { try await box.takeBack(entry.id, as: session.key) } catch {
                guard error == .refused else { throw error }
                // It isn't of this account.
                try mine.isOfSomeOther(entry.id)
                continue
            }
            try shelf.leaveOut([entry.id])
            try mine.isGone(entry.id)
        }
    }

    // MARK: The account

    public nonisolated var isSignedIn: Bool { safe.session != nil }

    /// The hiker goes on with the account, such as with a photo, and doesn't want to delete it any more.
    public nonisolated func goesOn() throws { try mine.isToLeave(false) }

    /// Whether that is another Apple Account than the one that the hiker is signed in with.
    public nonisolated func isOfAnother(_ proof: SignInProof) -> Bool {
        safe.session?.account.map { $0 != proof.account } ?? false
    }

    /// Throws `.stopped` when a hike has begun, or begins meanwhile. Then the hiker isn't signed in.
    public func signIn(_ proof: SignInProof, mayConnect: @escaping @Sendable () async -> Bool) async throws {
        try await next { [box, safe, mine] in
            await Self.attempt {
                try await Self.goOn(mayConnect)
                let session = try await box.signIn(proof)
                try await Self.goOn(mayConnect)
                try safe.keep(AccountSession(key: session, account: proof.account))
                // Whoever signs in again wants the account.
                try? mine.isToLeave(false)
            }
        }.get()
    }

    /// Everything of this account that was published or waits is gone with that. Without an answer nobody knows whether it is, and `OfferedRoutes.isLeaving` says so
    /// until it has worked. Whatever comes of it, what still waited to be sent isn't sent any more.
    public func deleteAccount(
        _ proof: SignInProof, mayConnect: @escaping @Sendable () async -> Bool
    ) async throws -> Bool {
        // Before its turn comes: a round that is under way looks at that right before it sends each route.
        try mine.stopSending(to: proof.account)
        return try await next { [box, safe, mine, shelf] in
            await Self.attempt {
                try await Self.goOn(mayConnect)
                // First what has to be known here if the answer never comes.
                try shelf.leaveOut(mine.entries.filter { !$0.isOfAnother(than: proof.account) }.map(\.id))
                let wasLeaving = try mine.isLeaving
                try mine.isToLeave(true)
                let isEnded: Bool
                do { isEnded = try await box.deleteAccount(proof) } catch {
                    // Nothing has left, or the service has said no.
                    let problem = error as? RouteBoxProblem
                    if problem == .noConnection || problem == .signIn, !Task.isCancelled {
                        try? mine.isToLeave(wasLeaving)
                    }
                    throw error
                }
                // It is deleted, whatever works here.
                try? safe.keep(nil)
                try? mine.forgetAll(of: proof.account)
                return isEnded
            }
        }.get()
    }

    private static func goOn(_ mayConnect: @Sendable () async -> Bool) async throws {
        guard await isFree(mayConnect) else { throw RouteBoxProblem.stopped }
    }

    /// A request that is stopped says only that it has failed.
    private static func attempt<Value: Sendable>(
        _ work: @Sendable () async throws -> Value
    ) async -> Result<Value, any Error> {
        do { return .success(try await work()) } catch {
            return .failure(Task.isCancelled ? RouteBoxProblem.stopped : error)
        }
    }
}
