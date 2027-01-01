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
        try ask("sign-in") {
            $0.session = "session \(proof.token)"
            return .success("session \(proof.token)")
        }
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
        try ask("report") { state -> Result<Void, RouteBoxProblem> in
            state.reports.append("\(id) \(reason)")
            return .success(())
        }
    }
    func deleteAccount(_ proof: SignInProof) async throws(RouteBoxProblem) -> Bool {
        try ask("delete") {
            ($0.waiting, $0.standing, $0.session) = ([:], [], nil)
            return .success(proof.code == "code")
        }
    }
}

final class FakeSafe: SessionSafe {
    private let value: Mutex<String?>
    init(_ session: String? = "session") { value = Mutex(session) }
    var session: String? { value.withLock(\.self) }
    func keep(_ session: String?) throws { value.withLock { $0 = session } }
}

struct RoutePublisherTests {
    private let folder: URL
    private let mine: OfferedRoutes
    private let shelf: RouteShelf
    private let box = FakeRouteBox()
    private let safe = FakeSafe()
    private let publisher: RoutePublisher

    init() throws {
        folder = try temporaryFolder().appending(path: "Publishing", directoryHint: .isDirectory)
        mine = OfferedRoutes(folder: folder)
        shelf = RouteShelf(folder: folder, keys: [])
        publisher = RoutePublisher(mine: mine, shelf: shelf, box: box, safe: safe)
        box.state.withLock { $0.list = Data(#"{"format":1,"routes":[]}"#.utf8) }
    }

    private func offer(_ name: String = "Evening loop", problem: RouteOffer.Problem? = nil) -> RouteOffer {
        RouteOffer(route: testRoute(name), problem: problem, places: [])
    }
    @discardableResult
    private func run(_ wish: RoutePublisher.Wish = [], _ mayConnect: Bool = true) async -> RouteBoxProblem? {
        await publisher.run(wish) { mayConnect }
    }
    private var states: [OfferedRoutes.State] { get throws { try mine.entries.map(\.state) } }

    @Test func isNotLiveYet() {
        #expect(!PublishedRoutes.isLive)
        #expect(SigningKey.forRoutes.isEmpty)
    }

    @Test func sendsARouteOnce() async throws {
        #expect(await run() == nil)
        #expect(box.asked.isEmpty)
        let (offer, route) = (offer(), UUID())
        #expect(try mine.offer(offer, of: route))
        #expect(try states == [.sending] && mine.isWaiting)
        #expect(await run() == nil)
        #expect(try states == [.waiting] && !mine.isWaiting)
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
        // It can be published again at once, under another ID.
        #expect(try mine.offer(self.offer(), of: route))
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
        try await publisher.signIn(SignInProof(token: "t", nonce: .init(), code: "code"))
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
        #expect(try mine.isWaiting)
        #expect(await run() == nil)
        #expect(box.state.withLock(\.reports) == ["abc closed"])
        #expect(try !mine.isWaiting)
        // One that it will never take isn't tried for ever.
        try mine.report("abc", for: "new")
        box.state.withLock { $0.problems = [.refused] }
        #expect(await run() == nil)
        #expect(try !mine.isWaiting)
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
        #expect(try await publisher.deleteAccount(SignInProof(token: "t", nonce: .init(), code: "code")))
        #expect(try mine.entries.isEmpty && !publisher.isSignedIn)
        #expect(box.state.withLock(\.waiting).isEmpty)
        // Without an answer nothing changes here, and it can be tried again.
        try safe.keep("session")
        try mine.offer(offer(), of: UUID())
        box.state.withLock { $0.problems = [.notNow] }
        await #expect(throws: RouteBoxProblem.notNow) {
            try await publisher.deleteAccount(SignInProof(token: "t", nonce: .init(), code: "code"))
        }
        #expect(try mine.entries.count == 1 && publisher.isSignedIn)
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
