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

    public init(token: String, nonce: Nonce, code: String) {
        (self.token, self.nonce, self.code) = (token, nonce.value, code)
    }
}

/// Where the session is kept: the keychain, or a stand-in for tests.
public protocol SessionSafe: Sendable {
    var session: String? { get }
    func keep(_ session: String?) throws
}

/// Sends what the hiker offers, takes back and reports, and gets what others have published. Like `HikeSender` it only tries when it is
/// asked to, and never during a hike.
public actor RoutePublisher {
    private let mine: OfferedRoutes
    private let shelf: RouteShelf
    private let box: any RouteBox
    private let safe: any SessionSafe
    private let last = Mutex<Task<RouteBoxProblem?, Never>?>(nil)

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
        let round = last.withLock { last in
            let before = last
            let round = Task {
                await withTaskCancellationHandler {
                    _ = await before?.value
                } onCancel: {
                    before?.cancel()
                }
                return await self.round(wish, mayConnect)
            }
            last = round
            return round
        }
        return await round.value
    }

    /// Stops at once, also in the middle of a request: a hike begins.
    public nonisolated func stop() {
        let round = last.withLock(\.self)
        round?.cancel()
    }

    private func round(_ wish: Wish, _ mayConnect: @Sendable () async -> Bool) async -> RouteBoxProblem? {
        var problem: RouteBoxProblem?
        do {
            try await send(mayConnect)
            if wish.contains(.standing), let session = safe.session {
                try await check(mayConnect)
                try mine.take(try await box.standing(as: session))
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
        guard await mayConnect(), !Task.isCancelled else { throw CancellationError() }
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
        for entry in try mine.entries where [.sending, .takingBack].contains(entry.state) {
            try await check(mayConnect)
            guard let session = safe.session else { throw RouteBoxProblem.signIn }
            // As it is now, not as it was when the round began.
            if let now = try mine.entries.first(where: { $0.id == entry.id }), now.state == .sending,
                let route = now.published
            {
                do throws(RouteBoxProblem) {
                    try await box.publish(route, as: session)
                    try? mine.became(entry.id, .waiting)
                } catch {
                    switch error {
                    case .tooMany: try mine.became(entry.id, .notTaken(.tooMany))
                    case .blocked: try mine.became(entry.id, .notTaken(.blocked))
                    case .refused: try mine.became(entry.id, .notTaken(.other))
                    case .noConnection, .notNow, .signIn: throw error
                    }
                }
            }
            guard try mine.entries.contains(where: { $0.id == entry.id && $0.state == .takingBack }) else { continue }
            try await check(mayConnect)
            do throws(RouteBoxProblem) { try await box.takeBack(entry.id, as: session) } catch {
                // It isn't ours, so there is nothing to take back.
                if error != .refused { throw error }
            }
            try mine.isGone(entry.id)
        }
    }

    // MARK: The account

    public nonisolated var isSignedIn: Bool { safe.session != nil }

    public func signIn(_ proof: SignInProof) async throws {
        try safe.keep(try await box.signIn(proof))
    }

    /// Everything that was published or waits is gone with that.
    public func deleteAccount(_ proof: SignInProof) async throws -> Bool {
        let isEnded = try await box.deleteAccount(proof)
        try safe.keep(nil)
        try mine.forgetAll()
        return isEnded
    }
}
