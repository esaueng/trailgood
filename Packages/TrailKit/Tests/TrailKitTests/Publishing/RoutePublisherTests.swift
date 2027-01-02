import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// The service in memory, for one account, which does wrong whatever a test wants.
final class FakeRouteBox: RouteBox {
    struct State {
        var waiting: [PublishedRoute.ID: PublishedRoute] = [:]
        var standing: [Standing.One] = []
        var gone: Set<PublishedRoute.ID> = []
        var list = Data()
        var reports: [String] = []
        /// What happens to the next requests, in order. Nil when one goes well.
        var problems: [RouteBoxProblem?] = []
        var losesAnswers = false
        var session: String? = "session"
        var isBlocked = false
        var asked: [String] = []
    }
    let state = Mutex(State())
    let onPublish = Mutex<(@Sendable () async -> Void)?>(nil)
    let onReport = Mutex<(@Sendable () async -> Void)?>(nil)
    /// Before the service signs in or deletes the account.
    let onAccount = Mutex<(@Sendable () async -> Void)?>(nil)
    /// Whether it does what a stopped request has asked for. The app can't know.
    let doesItAnyway = Mutex(false)
    private func account() async throws(RouteBoxProblem) {
        await onAccount.withLock { $0 }?()
        if Task.isCancelled, !doesItAnyway.withLock({ $0 }) { throw .notNow }
    }
    private func isHeard() throws(RouteBoxProblem) { if Task.isCancelled { throw .notNow } }
    var asked: [String] { state.withLock(\.asked) }

    private func ask<Answer>(
        _ what: String, _ session: String? = nil, _ answer: (inout State) -> Result<Answer, RouteBoxProblem>
    ) throws(RouteBoxProblem) -> Answer {
        let answer = state.withLock { state -> Result<Answer, RouteBoxProblem> in
            state.asked.append(what)
            if !state.problems.isEmpty, let problem = state.problems.removeFirst() { return .failure(problem) }
            if let session, session != state.session { return .failure(.signIn) }
            return answer(&state)
        }
        return try answer.get()
    }

    func list() async throws(RouteBoxProblem) -> Data { try ask("list") { .success($0.list) } }
    func signIn(_ proof: SignInProof) async throws(RouteBoxProblem) -> String {
        try await account()
        let session = try ask("sign-in") { state -> Result<String, RouteBoxProblem> in
            state.session = "session \(proof.token)"
            return .success("session \(proof.token)")
        }
        // An answer can come at the last moment.
        return session
    }
    func publish(_ route: PublishedRoute, as session: String) async throws(RouteBoxProblem) {
        await onPublish.withLock { $0 }?()
        try ask("publish", session) { state -> Result<Void, RouteBoxProblem> in
            if state.isBlocked { return .failure(.blocked) }
            if state.gone.contains(route.id) { return .failure(.refused) }
            if state.waiting.updateValue(route, forKey: route.id) == nil {
                state.standing.append(.init(id: route.id, name: route.name, state: "waiting"))
            }
            return state.losesAnswers ? .failure(.notNow) : .success(())
        }
    }
    func takeBack(_ id: PublishedRoute.ID, as session: String) async throws(RouteBoxProblem) {
        try ask("take-back", session) { state -> Result<Void, RouteBoxProblem> in
            state.waiting[id] = nil
            state.standing.removeAll { $0.id == id }
            state.gone.insert(id)
            return .success(())
        }
    }
    func standing(as session: String) async throws(RouteBoxProblem) -> Standing {
        try ask("standing", session) { .success(Standing(blocked: $0.isBlocked, routes: $0.standing)) }
    }
    func report(_ id: PublishedRoute.ID, for reason: String) async throws(RouteBoxProblem) {
        await onReport.withLock { $0 }?()
        try ask("report") { state -> Result<Void, RouteBoxProblem> in
            state.reports.append("\(id) \(reason)")
            return .success(())
        }
    }
    func deleteAccount(_ proof: SignInProof) async throws(RouteBoxProblem) -> Bool {
        try await account()
        let isEnded = try ask("delete") { state -> Result<Bool, RouteBoxProblem> in
            (state.waiting, state.standing, state.session) = ([:], [], nil)
            return .success(proof.code == "code")
        }
        try isHeard()
        return isEnded
    }
}

final class FakeSafe: SessionSafe {
    private let value: Mutex<AccountSession?>
    init(_ key: String? = "session", of account: String = "me") {
        value = Mutex(key.map { AccountSession(key: $0, account: account) })
    }
    var session: AccountSession? { value.withLock(\.self) }
    func keep(_ session: AccountSession?) throws { value.withLock { $0 = session } }
    func keep(_ key: String, of account: String = "me") throws { try keep(AccountSession(key: key, account: account)) }
}

struct RoutePublisherTests {
    private let folder: URL
    private let mine: OfferedRoutes
    private let shelf: RouteShelf
    private let box = FakeRouteBox()
    private let safe = FakeSafe(of: Self.account("me"))
    private let publisher: RoutePublisher

    init() throws {
        folder = try temporaryFolder().appending(path: "Publishing", directoryHint: .isDirectory)
        mine = OfferedRoutes(folder: folder)
        shelf = RouteShelf(folder: folder, keys: [])
        publisher = RoutePublisher(mine: mine, shelf: shelf, box: box, safe: safe)
        box.state.withLock { $0.list = Data(#"{"format":1,"routes":[]}"#.utf8) }
    }

    /// As the hiker with that Apple Account is known here.
    private static func account(_ user: String) -> String {
        SignInProof(token: "", nonce: .init(), code: "", user: user).account
    }
    private func offer(_ name: String = "Evening loop", problem: RouteOffer.Problem? = nil) -> RouteOffer {
        RouteOffer(route: testRoute(name), problem: problem, places: [])
    }
    @discardableResult
    private func run(_ wish: RoutePublisher.Wish = [], _ mayConnect: Bool = true) async -> RouteBoxProblem? {
        await publisher.run(wish) { mayConnect }
    }
    private var states: [OfferedRoutes.State] { get throws { try mine.entries.map(\.state) } }

    @Test func isLive() {
        #expect(PublishedRoutes.isLive)
        // A key that can't be read would be left out without a word.
        #expect(SigningKey.forRoutes.map(\.id) == ["routes-1"])
    }

    @Test func sendsARouteOnce() async throws {
        #expect(await run() == nil)
        #expect(box.asked.isEmpty)
        let (offer, route) = (offer(), UUID())
        #expect(try mine.offer(offer, of: route))
        #expect(try states == [.sending] && mine.isWaiting())
        #expect(await run() == nil)
        #expect(try states == [.waiting] && !mine.isWaiting())
        #expect(box.state.withLock(\.waiting) == [offer.route.id: offer.route])
        // Nothing goes twice, and the same route isn't offered twice.
        #expect(try !mine.offer(self.offer(), of: route))
        await run()
        #expect(box.asked == ["publish"])
        #expect(try !mine.offer(self.offer(problem: .closed), of: UUID()))
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test(arguments: [RouteBoxProblem.noConnection, .notNow])
    func waitsForAConnectionAndTheEndOfAHike(problem: RouteBoxProblem) async throws {
        try mine.offer(offer(), of: UUID())
        #expect(await run([.standing, .others], false) == nil)
        #expect(box.asked.isEmpty)
        box.state.withLock { $0.problems = [problem] }
        #expect(await run() == problem)
        #expect(try states == [.sending])
        let again = RoutePublisher(mine: OfferedRoutes(folder: folder), shelf: shelf, box: box, safe: safe)
        #expect(await again.run { true } == nil)
        #expect(try states == [.waiting])
    }

    @Test func aLostAnswerDoesNoHarm() async throws {
        try mine.offer(offer(), of: UUID())
        box.state.withLock { $0.losesAnswers = true }
        #expect(await run() == .notNow)
        box.state.withLock { $0.losesAnswers = false }
        #expect(await run() == nil)
        #expect(try states == [.waiting] && box.state.withLock(\.waiting).count == 1)
    }

    @Test func saysWhatBecameOfThem() async throws {
        let offers = ["One", "Two", "Three"].map { offer($0) }
        for offer in offers { try mine.offer(offer, of: UUID()) }
        await run()
        box.state.withLock {
            $0.standing = [
                .init(id: offers[0].route.id, name: "One", state: "published"),
                .init(id: offers[1].route.id, state: "refused", reason: "closed"),
                // From another iPhone, and with words of a newer service.
                .init(id: "other", name: "Old one", state: "later"),
            ]
        }
        #expect(await run(.standing) == nil)
        let entries = try mine.entries
        #expect(entries.map(\.name) == ["One", "Two", "Old one"])
        #expect(entries.map(\.state) == [.published, .refused("closed"), .waiting])
        #expect(entries[2].route == nil)
        // That one can be taken back here too.
        try mine.takeBack("other")
        await run()
        #expect(try mine.entries.count == 2 && box.state.withLock(\.gone) == ["other"])
    }

    @Test(arguments: [
        (RouteBoxProblem.tooMany, OfferedRoutes.Trouble.tooMany), (.blocked, .blocked), (.refused, .other),
    ])
    func saysWhenTheServiceDoesNotTakeIt(problem: RouteBoxProblem, trouble: OfferedRoutes.Trouble) async throws {
        let route = UUID()
        try mine.offer(offer("One"), of: route)
        try mine.offer(offer("Two"), of: UUID())
        box.state.withLock { $0.problems = [problem] }
        #expect(await run() == nil)
        #expect(try states == [.notTaken(trouble), .waiting])
        // Nothing is there to take back, and it can be tried again.
        #expect(try mine.offer(offer("One again"), of: route))
        await run()
        #expect(try mine.entries.map(\.name) == ["Two", "One again"])
        #expect(box.asked == ["publish", "publish", "publish"])
    }

    @Test func takesBackWhatIsThere() async throws {
        let (offer, route) = (offer(), UUID())
        try mine.offer(offer, of: route)
        await run()
        try mine.takeBack(offer.route.id)
        #expect(try states == [.takingBack])
        box.state.withLock { $0.problems = [.noConnection] }
        #expect(await run() == .noConnection)
        #expect(try states == [.takingBack])
        // It can be published again at once, from the same page and under another ID.
        #expect(try mine.offer(offer.anew, of: route))
        await run()
        #expect(try states == [.waiting])
        #expect(box.state.withLock { $0.waiting.count == 1 && $0.waiting[offer.route.id] == nil })
    }

    /// Whatever became of it, nothing stays there that the hiker took back.
    @Test(arguments: [nil, RouteBoxProblem.notNow, .tooMany, .noConnection])
    func takesBackWhatIsJustOnItsWay(problem: RouteBoxProblem?) async throws {
        let offer = offer()
        try mine.offer(offer, of: UUID())
        box.state.withLock { $0.problems = [problem] }
        box.onPublish.withLock { onPublish in onPublish = { [mine] in try? mine.takeBack(offer.route.id) } }
        await run()
        await run()
        #expect(try mine.entries.isEmpty)
        #expect(box.state.withLock { $0.waiting.isEmpty && $0.gone == [offer.route.id] })
    }

    @Test func aRefusedOneIsTakenBackForANewOne() async throws {
        let (offer, route) = (offer(), UUID())
        try mine.offer(offer, of: route)
        await run()
        box.state.withLock { $0.standing[0] = .init(id: offer.route.id, state: "refused", reason: "name") }
        await run(.standing)
        #expect(try states == [.refused("name")])
        #expect(try mine.offer(self.offer("Better"), of: route))
        await run()
        #expect(try mine.entries.map(\.name) == ["Better"])
        #expect(box.state.withLock(\.gone) == [offer.route.id])
    }

    @Test func deletingTheRouteTakesItBack() async throws {
        let route = UUID()
        try mine.offer(offer(), of: route)
        await run()
        try mine.forget(UUID())
        #expect(try states == [.waiting])
        try mine.forget(route)
        #expect(try states == [.takingBack] && mine.entries[0].route == nil)
        await run()
        #expect(try mine.entries.isEmpty && box.state.withLock(\.waiting).isEmpty)
    }

    /// The service has ended the session.
    @Test func asksToSignInAgain() async throws {
        try mine.offer(offer(), of: UUID())
        box.state.withLock { $0.session = "another" }
        #expect(await run() == .signIn)
        #expect(!publisher.isSignedIn && safe.session == nil)
        #expect(try states == [.sending])
        let count = box.asked.count
        #expect(await run() == .signIn)
        #expect(box.asked.count == count)
        try await publisher.signIn(proof) { true }
        #expect(await run() == nil)
        #expect(try states == [.waiting])
    }

    @Test func aBlockedAccountIsToldSo() async throws {
        try mine.offer(offer(), of: UUID())
        await run()
        box.state.withLock { ($0.isBlocked, $0.standing) = (true, []) }
        await run(.standing)
        #expect(try mine.entries.isEmpty)
        try mine.offer(offer(), of: UUID())
        await run()
        #expect(try states == [.notTaken(.blocked)])
    }

    @Test func reportsNeedNoAccount() async throws {
        try safe.keep(nil)
        try mine.report("abc", for: "closed")
        try mine.report("abc", for: "closed")
        box.state.withLock { $0.problems = [.noConnection] }
        #expect(await run() == .noConnection)
        #expect(try mine.isWaiting())
        #expect(await run() == nil)
        #expect(box.state.withLock(\.reports) == ["abc closed"])
        #expect(try !mine.isWaiting())
        // One that it will never take isn't tried for ever.
        try mine.report("abc", for: "new")
        box.state.withLock { $0.problems = [.refused] }
        #expect(await run() == nil)
        #expect(try !mine.isWaiting())
    }

    @Test func getsTheListOnceADay() async throws {
        #expect(await run(.others) == nil)
        await run(.others)
        #expect(box.asked == ["list"])
    }

    /// The old list is still good.
    @Test func aListThatDoesNotComeIsNoProblem() async throws {
        box.state.withLock { $0.problems = [.notNow] }
        #expect(await run(.others) == nil)
        box.state.withLock { $0.list = Data("<html>".utf8) }
        #expect(await run(.others) == nil)
        #expect(shelf.isOld())
    }

    @Test func aDeletedAccountLeavesNothing() async throws {
        try mine.offer(offer(), of: UUID())
        await run()
        #expect(try await publisher.deleteAccount(proof) { true })
        #expect(try mine.entries.isEmpty && !publisher.isSignedIn)
        #expect(box.state.withLock(\.waiting).isEmpty)
        // Without an answer nothing changes here, and it can be tried again.
        try safe.keep("session", of: Self.account("me"))
        try mine.offer(offer(), of: UUID())
        box.state.withLock { $0.problems = [.notNow] }
        await #expect(throws: RouteBoxProblem.notNow) {
            try await publisher.deleteAccount(proof) { true }
        }
        #expect(try states == [.notTaken(.leaving)] && publisher.isSignedIn)
    }

    @Test func aHikeThatBeginsStopsIt() async throws {
        try mine.offer(offer(), of: UUID())
        let (began, hasBegun) = AsyncStream.makeStream(of: Void.self)
        box.onPublish.withLock { onPublish in
            onPublish = {
                hasBegun.yield()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        box.state.withLock { $0.problems = [.noConnection] }
        async let problem = publisher.run(.others) { true }
        for await _ in began { break }
        publisher.stop()
        #expect(await problem == nil)
        #expect(box.asked == ["publish"])
        #expect(try states == [.sending])
    }

    // MARK: A hike begins while the account is in work

    private let proof = SignInProof(token: "t", nonce: .init(), code: "code", user: "me")
    /// Stops everything as soon as the service has been asked.
    private func stopping<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async -> Result<
        Value, any Error
    > {
        let (began, hasBegun) = AsyncStream.makeStream(of: Void.self)
        box.onAccount.withLock {
            $0 = {
                hasBegun.yield()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        let task = Task { try await work() }
        for await _ in began { break }
        publisher.stop()
        defer { box.onAccount.withLock { $0 = nil } }
        return await task.result
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aHikeThatBeginsStopsTheSignIn(wentThrough: Bool) async throws {
        try safe.keep(nil)
        box.doesItAnyway.withLock { $0 = wentThrough }
        let result = await stopping { [publisher, proof] in try await publisher.signIn(proof) { true } }
        #expect(throws: RouteBoxProblem.stopped) { try result.get() }
        #expect(safe.session == nil && !publisher.isSignedIn)
        // And it works after the hike.
        try await publisher.signIn(proof) { true }
        #expect(publisher.isSignedIn)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aHikeThatBeginsStopsTheDeletion(wentThrough: Bool) async throws {
        try mine.offer(offer("There"), of: UUID())
        await run()
        try mine.offer(offer("Not sent yet"), of: UUID())
        box.doesItAnyway.withLock { $0 = wentThrough }
        let result = await stopping { [publisher, proof] in try await publisher.deleteAccount(proof) { true } }
        #expect(throws: RouteBoxProblem.stopped) { try result.get() }
        // Nothing here says that it is deleted, or that it isn't.
        #expect(try mine.isLeaving && mine.entries.map(\.name) == ["There", "Not sent yet"])
        #expect(box.state.withLock(\.waiting).isEmpty == wentThrough)
        // Nothing more is sent to an account that the hiker doesn't want.
        let count = box.asked.count
        await run()
        #expect(try box.asked.count == count && !mine.isWaiting())
        #expect(try await publisher.deleteAccount(proof) { true })
        #expect(try !mine.isLeaving && mine.entries.isEmpty && !publisher.isSignedIn)
    }

    /// It has to wait, and the hike begins before its turn comes.
    @Test(.timeLimit(.minutes(1))) func whatWaitsForItsTurnIsStoppedToo() async throws {
        try mine.offer(offer(), of: UUID())
        let (began, hasBegun) = AsyncStream.makeStream(of: Void.self)
        box.onPublish.withLock {
            $0 = {
                hasBegun.yield()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        box.state.withLock { $0.problems = [.noConnection] }
        async let round = publisher.run { true }
        for await _ in began { break }
        let deleting = Task { [publisher, proof] in try await publisher.deleteAccount(proof) { true } }
        try await Task.sleep(for: .milliseconds(200))
        publisher.stop()
        await #expect(throws: RouteBoxProblem.stopped) { _ = try await deleting.value }
        #expect(await round == nil)
        // It was never asked for, so nothing is open. The route was on its way as the hiker confirmed, and isn't wanted any more.
        #expect(try states == [.takingBack])
        #expect(try box.asked == ["publish"] && !mine.isLeaving && publisher.isSignedIn)
        await run()
        #expect(try box.asked == ["publish", "take-back"] && mine.entries.isEmpty)
    }

    @Test func aDeletionIsOnlyOpenWhenNobodyKnows() async throws {
        for (problem, isOpen) in [(RouteBoxProblem.noConnection, false), (.signIn, false), (.notNow, true)] {
            box.state.withLock { $0.problems = [problem] }
            await #expect(throws: problem) { try await publisher.deleteAccount(proof) { true } }
            #expect(try mine.isLeaving == isOpen)
        }
        // A later try that never left says nothing about the one before.
        box.state.withLock { $0.problems = [.noConnection] }
        await #expect(throws: RouteBoxProblem.noConnection) { try await publisher.deleteAccount(proof) { true } }
        #expect(try mine.isLeaving)
        // Whoever goes on with the account doesn't want that any more.
        try await publisher.signIn(proof) { true }
        #expect(try !mine.isLeaving)
    }

    /// Whoever asks for that doesn't want to publish any more, whatever comes of it.
    @Test(arguments: [RouteBoxProblem.notNow, .noConnection, .signIn, nil], [false, true])
    func whatStillWaitsIsNotPublishedAfterADeletion(problem: RouteBoxProblem?, wentThrough: Bool) async throws {
        try mine.offer(offer("There"), of: UUID())
        await run()
        let (waiting, route) = (offer("Waiting"), UUID())
        try mine.offer(waiting, of: route)
        // It didn't leave, as there was no connection.
        box.state.withLock { $0.problems = [.noConnection] }
        await run()
        box.onAccount.withLock { [box] in
            $0 = { if wentThrough { box.state.withLock { ($0.waiting, $0.standing, $0.session) = ([:], [], nil) } } }
        }
        box.state.withLock { $0.problems = [problem] }
        _ = try? await publisher.deleteAccount(proof) { problem != nil }
        #expect(try mine.entries.last?.state == .notTaken(.leaving))
        // The hiker signs in again to look.
        box.onAccount.withLock { $0 = nil }
        box.state.withLock { $0.session = "session" }
        try await publisher.signIn(proof) { true }
        await run(.standing)
        await run()
        #expect(try mine.entries.last?.state == .notTaken(.leaving) && !mine.isWaiting())
        #expect(box.state.withLock { $0.waiting[waiting.route.id] == nil })
        // Only when they want it.
        #expect(try mine.offer(waiting.anew, of: route))
        await run()
        #expect(try mine.entries.last?.state == .waiting)
        #expect(box.state.withLock { $0.waiting.values.map(\.name).contains("Waiting") })
    }

    /// A report takes its time, and the same round would go on with the route. The deletion has to wait for that round.
    @Test(.timeLimit(.minutes(1)), arguments: [nil, RouteBoxProblem.notNow, .noConnection])
    func whatIsBehindASlowReportIsNotPublishedOnceTheDeletionIsConfirmed(problem: RouteBoxProblem?) async throws {
        try mine.report(testRoute("Theirs").id, for: "other")
        try mine.offer(offer(), of: UUID())
        let (began, hasBegun) = AsyncStream.makeStream(of: Void.self)
        let (answer, answers) = AsyncStream.makeStream(of: Void.self)
        box.onReport.withLock {
            $0 = {
                hasBegun.yield()
                for await _ in answer { break }
            }
        }
        // The report goes well.
        box.state.withLock { $0.problems = [nil, problem] }
        async let round = publisher.run { true }
        for await _ in began { break }
        let deleting = Task { [publisher, proof] in try await publisher.deleteAccount(proof) { true } }
        // It is written down while the report still waits for its answer.
        for _ in 0..<200 where try states == [.sending] { try await Task.sleep(for: .milliseconds(10)) }
        #expect(try states == [.notTaken(.leaving)])
        #expect(box.asked.isEmpty)
        answers.yield()
        #expect(await round == nil)
        if let problem {
            await #expect(throws: problem) { _ = try await deleting.value }
            #expect(try states == [.notTaken(.leaving)])
        } else {
            #expect(try await deleting.value)
            #expect(try states.isEmpty)
        }
        await run()
        // What was reported has nothing to do with the account.
        #expect(box.asked == ["report", "delete"])
        #expect(box.state.withLock { $0.reports.count == 1 && $0.standing.isEmpty })
    }

    /// It was sent, and no answer came. So it may be there, and is taken back.
    @Test func whatMayBeThereIsTakenBackAfterADeletion() async throws {
        let offer = offer()
        try mine.offer(offer, of: UUID())
        box.state.withLock { $0.losesAnswers = true }
        await run()
        // Later there is no connection, which says nothing about the first try.
        box.state.withLock { ($0.losesAnswers, $0.problems) = (false, [.noConnection, .notNow]) }
        await run()
        #expect(box.state.withLock { $0.waiting.count } == 1)
        await #expect(throws: RouteBoxProblem.notNow) { try await publisher.deleteAccount(proof) { true } }
        #expect(try states == [.takingBack])
        await run()
        #expect(try mine.entries.isEmpty && box.state.withLock(\.waiting).isEmpty)
    }

    /// A hike can begin after the app has looked, and before `stop` knows of the step.
    @Test(arguments: ["sign-in", "delete"]) func looksAgainRightBeforeItConnects(what: String) async throws {
        try safe.keep(nil)
        try mine.offer(offer(), of: UUID())
        await #expect(throws: RouteBoxProblem.stopped) {
            if what == "delete" {
                _ = try await publisher.deleteAccount(proof) { false }
            } else {
                try await publisher.signIn(proof) { false }
            }
        }
        #expect(try box.asked.isEmpty && !mine.isLeaving && !publisher.isSignedIn)
        #expect(try states == [what == "delete" ? .notTaken(.leaving) : .sending])
    }

    // MARK: Another Apple Account

    /// From here on the hiker is signed in with this one, and the service only knows what that one has published.
    private func signIn(_ account: String, knows routes: [PublishedRoute.ID] = []) throws {
        try safe.keep(account, of: Self.account(account))
        box.state.withLock {
            ($0.session, $0.standing) = (account, routes.map { .init(id: $0, name: "N", state: "published") })
        }
    }

    @Test func anotherAccountTakesNothingAway() async throws {
        let (one, two, route) = (offer("One"), offer("Two"), UUID())
        try mine.offer(one, of: UUID())
        try mine.offer(two, of: route)
        await run()
        let secret = Curve25519.Signing.PrivateKey()
        let key = try #require(SigningKey(id: "k", base64: secret.publicKey.rawRepresentation.base64EncodedString()))
        try shelf.take(testList([one.route, two.route], key: "k", by: secret))
        try signIn("other", knows: ["theirs"])
        #expect(await run(.standing) == nil)
        // It says nothing of them, and that isn't that they are gone.
        #expect(try states == [.waiting, .waiting, .published])
        #expect(try mine.entries.map { $0.isOfAnother(than: Self.account("other")) } == [true, true, false])
        #expect(RouteShelf(folder: folder, keys: [key]).routes().count == 2 && shelf.leftOut.isEmpty)

        // Taking one back, or deleting the route, waits for the account that it was published with. Nothing else waits for that.
        try mine.takeBack(one.route.id)
        try mine.forget(route)
        let count = box.asked.count
        #expect(await run() == nil)
        #expect(try box.asked.count == count && mine.isWaiting() && !mine.isWaiting(as: safe.session))
        try mine.offer(offer("Three"), of: UUID())
        await run()
        #expect(try states == [.takingBack, .takingBack, .published, .waiting])

        try signIn("me", knows: [one.route.id, two.route.id])
        #expect(try mine.isWaiting(as: safe.session))
        #expect(await run(.standing) == nil)
        #expect(box.state.withLock { $0.gone == [one.route.id, two.route.id] })
        #expect(try mine.entries.map(\.name) == ["N", "Three"] && !mine.isWaiting())
    }

    /// It may have arrived with the first one, so it isn't sent again with the other.
    @Test(arguments: [true, false]) func whatWaitsGoesWithTheRightAccount(mayBeThere: Bool) async throws {
        try mine.offer(offer(), of: UUID())
        box.state.withLock { $0.problems = [mayBeThere ? .notNow : .noConnection] }
        await run()
        try signIn("other")
        #expect(await run() == nil)
        #expect(try states == [mayBeThere ? .sending : .waiting])
        #expect(try mine.entries[0].isOfAnother(than: Self.account("other")) == mayBeThere)
        try signIn("me")
        #expect(await run() == nil)
        #expect(try states == [.waiting] && box.asked.count == 2)
    }

    @Test(arguments: [true, false]) func deletingAnotherAccountLeavesTheseThere(works: Bool) async throws {
        let (there, waiting) = (offer("There"), offer("Waiting"))
        try mine.offer(there, of: UUID())
        await run()
        try mine.offer(waiting, of: UUID())
        try signIn("other")
        let other = SignInProof(token: "t", nonce: .init(), code: "code", user: "other")
        box.state.withLock { $0.problems = [works ? nil : .notNow] }
        _ = try? await publisher.deleteAccount(other) { true }
        // What never left would have gone to the account that is to go. It is only forgotten with that one.
        #expect(try mine.entries.map(\.name) == (works ? ["There"] : ["There", "Waiting"]))
        #expect(try states == [.waiting] + (works ? [] : [.notTaken(.leaving)]))
        #expect(try !shelf.leftOut.contains(there.route.id) && mine.isLeaving != works)
    }

    /// As it was written before that was kept.
    private func forgetWhose() throws {
        let file = folder.appending(path: "mine.json")
        var all = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var entries = try #require(all["entries"] as? [[String: Any]])
        for index in entries.indices {
            #expect(entries[index].removeValue(forKey: "account") as? String == Self.account("me"))
        }
        all["entries"] = entries
        try JSONSerialization.data(withJSONObject: all).write(to: file)
        #expect(try mine.entries.allSatisfy { $0.account == nil })
    }

    /// Published before that was kept.
    @discardableResult
    private func publishAsBefore() async throws -> PublishedRoute.ID {
        try mine.offer(offer("Old"), of: UUID())
        await run()
        try forgetWhose()
        return try mine.entries[0].id
    }

    /// Only the service knows whose that is, and says it once it is asked to take it back.
    @Test func oneOfAnUnknownAccountIsNotForgotten() async throws {
        let id = try await publishAsBefore()
        #expect(try mine.entries[0].isOfUnknown)
        try signIn("other")
        #expect(await run(.standing) == nil)
        #expect(try states == [.waiting] && mine.entries[0].isOfUnknown)
        try mine.takeBack(id)
        box.state.withLock { $0.problems = [.refused] }
        #expect(await run() == nil)
        #expect(try states == [.takingBack] && mine.entries[0].isOfAnother(than: Self.account("other")))
        #expect(try mine.isWaiting() && !mine.isWaiting(as: safe.session))
        let count = box.asked.count
        await run()
        #expect(box.asked.count == count)

        // Any other account may be the right one, and is tried without asking first how it stands.
        try signIn("third")
        box.state.withLock { $0.problems = [.refused] }
        #expect(await run() == nil)
        #expect(try states == [.takingBack] && box.asked.count == count + 1)
        try signIn("me", knows: [id])
        #expect(await run() == nil)
        #expect(try mine.entries.isEmpty && box.state.withLock(\.gone) == [id])
    }

    /// From then on it is known.
    @Test func theAccountThatHasItIsKept() async throws {
        let id = try await publishAsBefore()
        try signIn("me", knows: [id])
        #expect(await run(.standing) == nil)
        #expect(try states == [.published] && !mine.entries[0].isOfUnknown)
        #expect(try mine.entries[0].isOfAnother(than: Self.account("other")))
        box.state.withLock { $0.standing = [] }
        #expect(await run(.standing) == nil)
        #expect(try mine.entries.isEmpty)
    }

    /// Also when it is being taken back, as it may be of another account.
    @Test(arguments: [true, false]) func deletingAnAccountLeavesOneOfAnUnknownThere(isTakenBack: Bool) async throws {
        let id = try await publishAsBefore()
        if isTakenBack { try mine.takeBack(id) }
        try signIn("other")
        let other = SignInProof(token: "t", nonce: .init(), code: "code", user: "other")
        #expect(try await publisher.deleteAccount(other) { true })
        #expect(try states == [isTakenBack ? .takingBack : .waiting])
        try mine.takeBack(id)
        try signIn("me", knows: [id])
        #expect(await run() == nil)
        #expect(try mine.entries.isEmpty && box.state.withLock(\.gone) == [id])
    }

    /// The answer was lost, so it may be there, with an account that nobody knows. Sent again with another one, it would be taken for one that
    /// the service didn't want, and stay there.
    @Test func whatMayBeThereWithAnUnknownAccountIsNotSentAgain() async throws {
        try mine.offer(offer(), of: UUID())
        box.state.withLock { $0.problems = [.notNow] }
        await run()
        #expect(try states == [.sending])
        try forgetWhose()
        let id = try mine.entries[0].id
        try signIn("other")
        #expect(await run(.standing) == nil)
        #expect(try box.asked == ["publish", "standing"] && states == [.waiting] && mine.entries[0].isOfUnknown)
        try signIn("me", knows: [id])
        #expect(await run(.standing) == nil)
        #expect(try states == [.published] && !mine.entries[0].isOfUnknown)
    }

    /// What never left needs no account, nor an answer.
    @Test func whatNeverLeftIsGoneAtOnce() async throws {
        try safe.keep(nil)
        try mine.offer(offer(), of: UUID())
        #expect(await run() == .signIn)
        try mine.takeBack(mine.entries[0].id)
        #expect(try mine.entries.isEmpty && !mine.isWaiting() && box.asked.isEmpty)
    }

    // MARK: The hiker's own in the list

    /// The list on this iPhone has them until the next one comes, and they may not look like those of somebody else.
    @Test(arguments: ["taken back", "deleted here", "account", "elsewhere"])
    func onesOwnAreNeverThoseOfAnotherHiker(way: String) async throws {
        let (offer, route) = (offer(), UUID())
        try mine.offer(offer, of: route)
        await run()
        let secret = Curve25519.Signing.PrivateKey()
        let key = try #require(SigningKey(id: "k", base64: secret.publicKey.rawRepresentation.base64EncodedString()))
        let shelf = RouteShelf(folder: folder, keys: [key])
        let other = testRoute("Another")
        try shelf.take(testList([offer.route, other], key: "k", by: secret))
        #expect(shelf.routes().count == 2)
        switch way {
        case "taken back": try mine.takeBack(offer.route.id)
        case "deleted here": try mine.forget(route)
        case "account": _ = try await publisher.deleteAccount(proof) { true }
        default: box.state.withLock { $0.standing = [] }
        }
        await run(way == "account" ? [] : .standing)
        #expect(try mine.entries.isEmpty)
        #expect(shelf.routes() == [other])
        try shelf.take(testList([other], key: "k", by: secret))
        #expect(shelf.leftOut.isEmpty)
    }

    /// As on a locked phone. Nothing may be lost by that.
    @Test func leavesTheFileAloneWhenItCannotBeReadNow() async throws {
        try mine.offer(offer(), of: UUID())
        let file = folder.appending(path: "mine.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(throws: (any Error).self) { try mine.entries }
        #expect(throws: (any Error).self) { try mine.offer(offer(), of: UUID()) }
        #expect(await run() == .notNow)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try states == [.sending])
        #expect(await run() == nil)
    }

    /// The service still knows which there are.
    @Test func aDamagedFileIsFilledAgain() async throws {
        try mine.offer(offer(), of: UUID())
        await run()
        try Data("{".utf8).write(to: folder.appending(path: "mine.json"))
        #expect(try mine.entries.isEmpty)
        await run(.standing)
        #expect(try mine.entries.map(\.name) == ["Evening loop"] && states == [.waiting])
    }

    @Test func aFullDiskSaysSo() throws {
        var full = mine
        full.disk.willWrite = { throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: (any Error).self) { try full.offer(offer(), of: UUID()) }
        #expect(try mine.entries.isEmpty)
    }

    // MARK: The sign-in

    @Test func aNonceIsMadeEachTimeAndAppleGetsItsHash() {
        let (one, two) = (SignInProof.Nonce(), SignInProof.Nonce())
        #expect(one.value.wholeMatch(of: /[0-9a-f]{64}/) != nil && one.value != two.value)
        #expect(one.hash == SHA256.hash(data: Data(one.value.utf8)).hex)
    }
}
