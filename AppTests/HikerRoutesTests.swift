import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// When the app asks for routes of others, and sends the hiker's own. What is sent and what comes back is tested in TrailKit.
@MainActor
struct HikerRoutesTests {
    private final class Box: RouteBox {
        let asked = Mutex<[String]>([])
        let problem = Mutex<RouteBoxProblem?>(nil)
        let given = Mutex(Data(#"{"format":1,"routes":[]}"#.utf8))
        let gone = Mutex<Set<String>>([])
        /// Of another account than the one that asks.
        let notTheirs = Mutex<Set<String>>([])
        let there = Mutex<[String]>([])

        private func ask(_ what: String) throws(RouteBoxProblem) {
            asked.withLock { $0.append(what) }
            if let problem = problem.withLock({ $0 }) { throw problem }
        }
        func list() async throws(RouteBoxProblem) -> Data {
            try ask("list")
            return given.withLock { $0 }
        }
        func signIn(_ proof: SignInProof) async throws(RouteBoxProblem) -> String {
            try ask("sign-in")
            return "session"
        }
        func publish(_ route: PublishedRoute, as session: String) async throws(RouteBoxProblem) {
            try ask("publish")
            if gone.withLock({ $0.contains(route.id) }) { throw .refused }
        }
        func takeBack(_ id: PublishedRoute.ID, as session: String) async throws(RouteBoxProblem) {
            try ask("take-back")
            if notTheirs.withLock({ $0.contains(id) }) { throw .refused }
            gone.withLock { _ = $0.insert(id) }
        }
        func standing(as session: String) async throws(RouteBoxProblem) -> Standing {
            try ask("standing")
            return Standing(
                blocked: false,
                routes: there.withLock { $0.map { .init(id: $0, name: nil, state: "published", reason: nil) } })
        }
        func report(_ id: PublishedRoute.ID, for reason: String) async throws(RouteBoxProblem) {
            try ask("report \(id) \(reason)")
        }
        func deleteAccount(_ proof: SignInProof) async throws(RouteBoxProblem) -> Bool {
            try ask("delete")
            return false
        }
    }
    private final class Safe: SessionSafe {
        let kept = Mutex<AccountSession?>(AccountSession(key: "old", account: "old"))
        var session: AccountSession? { kept.withLock { $0 } }
        func keep(_ session: AccountSession?) throws { kept.withLock { $0 = session } }
    }
    private struct Apple: AppleSignIn {
        var user = "a"
        var meanwhile: @MainActor @Sendable () -> Void = {}
        func ask() async throws(SignInTrouble) -> SignInProof {
            await meanwhile()
            return SignInProof(token: "token", nonce: .init(), code: "code", user: user)
        }
    }

    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let box = Box()
    private let safe = Safe()
    private let secret = Curve25519.Signing.PrivateKey()
    private let key: SigningKey
    private let routes: HikerRoutes
    private var asked: [String] { box.asked.withLock { $0 } }

    init() throws {
        let own = try #require(
            SigningKey(id: "test", base64: secret.publicKey.rawRepresentation.base64EncodedString()))
        key = own
        routes = HikerRoutes(
            HikerRoutes.parts(in: folder, keys: [own], box: box, safe: safe, signIn: Apple()),
            pause: .milliseconds(100))
        routes.mayConnect = { true }
    }

    private let places = [
        Coordinate(latitude: 44.5, longitude: -84.7), Coordinate(latitude: 44.51, longitude: -84.7),
    ]
    private func route(_ name: String) -> PublishedRoute {
        PublishedRoute(id: PublishedRoute.newID(), name: name, length: 1112, line: RouteLine.encode(places))
    }
    private func offer(_ name: String = "Evening loop") -> RouteOffer {
        RouteOffer(route: route(name), problem: nil, places: places)
    }
    private func give(_ all: [PublishedRoute]) throws {
        let entries = try all.map { route in
            [
                "id": route.id, "name": route.name, "length": route.length, "line": route.line, "key": "test",
                "ed25519": try secret.signature(for: route.message(key: "test")).base64EncodedString(),
            ] as [String: Any]
        }
        let list = try JSONSerialization.data(withJSONObject: ["format": 1, "routes": entries])
        box.given.withLock { $0 = list }
    }
    private func until(_ isTrue: () -> Bool) async throws {
        for _ in 0..<500 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue())
    }

    /// Merging all of this may change nothing for anybody.
    @Test func switchedOffItDoesNothing() async throws {
        let off = HikerRoutes(nil)
        off.mayConnect = { true }
        off.isInFront = true
        off.cameToFront()
        off.run([.standing, .others])
        await off.open()
        try off.publish(offer(), of: UUID())
        try off.report("x", for: .closed)
        try await off.signIn()
        try off.forget(UUID()) {}
        #expect(!off.isOffered && !off.isBusy && !off.isSignedIn && off.mine.isEmpty && off.others.all.isEmpty)
        // As the app makes it, in a build like those that people get, it is on.
        #expect(PublishedRoutes.isLive && HikerRoutes().isOffered)
    }

    /// The keychain outlives the app.
    @Test func whoHasDeletedTheAppIsNotSignedIn() async throws {
        #expect(safe.session == nil && !routes.isSignedIn)
        try await routes.signIn()
        #expect(routes.isSignedIn && asked == ["sign-in"])
    }

    @Test func getsTheListOnceADay() async throws {
        let (one, two) = (route("One"), route("Two"))
        try give([one, two])
        routes.cameToFront()
        try await until { routes.others.all.count == 2 }
        routes.cameToFront()
        try await until { !routes.isBusy }
        #expect(asked == ["list"])
    }

    /// Reading a long list takes a while. On opening the app that is the one of yesterday, and the new one comes meanwhile.
    @Test func anOldListReadSlowlyDoesNotReplaceTheNewOne() async throws {
        let shelf = RouteShelf(folder: folder, keys: [key])
        let new = route("New")
        try give((0..<1500).map { route("Old \($0)") })
        try shelf.take(box.given.withLock { $0 })
        let slow = Task { await routes.open() }
        try await Task.sleep(for: .milliseconds(50))
        try give([new])
        try shelf.take(box.given.withLock { $0 })
        await routes.open()
        #expect(routes.others.all.map(\.id) == [new.id])
        await slow.value
        #expect(routes.others.all.map(\.id) == [new.id])
    }

    /// The same for one that is reported while the list is being read.
    @Test func aReportedRouteDoesNotComeBack() async throws {
        let all = (0..<1500).map { route("Number \($0)") }
        try give(all)
        try RouteShelf(folder: folder, keys: [key]).take(box.given.withLock { $0 })
        await routes.open()
        let slow = Task { await routes.open() }
        try await Task.sleep(for: .milliseconds(50))
        try routes.report(all[0].id, for: .danger)
        await slow.value
        #expect(routes.others[all[0].id] == nil)
        try await until { routes.others.all.count == all.count - 1 }
    }

    @Test func neverConnectsDuringAHike() async throws {
        routes.mayConnect = { false }
        try routes.publish(offer(), of: UUID())
        routes.cameToFront()
        await #expect(throws: RouteBoxProblem.notNow) { try await routes.signIn() }
        await #expect(throws: RouteBoxProblem.notNow) { try await routes.deleteAccount() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(asked.isEmpty && routes.mine.map(\.state) == [.sending])
        // After it, by itself.
        try safe.keep(AccountSession(key: "session", account: "a"))
        routes.isInFront = true
        routes.mayConnect = { true }
        routes.run()
        try await until { routes.mine.first?.state == .waiting }
        #expect(asked == ["publish"])
    }

    @Test func triesAgainUntilItWorks() async throws {
        try await routes.signIn()
        box.problem.withLock { $0 = .noConnection }
        routes.isInFront = true
        try routes.publish(offer(), of: UUID())
        try await until { asked.count >= 4 }
        #expect(routes.problem == .noConnection && routes.mine.map(\.state) == [.sending])
        box.problem.withLock { $0 = nil }
        try await until { routes.mine.first?.state == .waiting }
        let last = asked.count
        try await Task.sleep(for: .milliseconds(400))
        #expect(asked.count == last)
    }

    /// Only the hiker can do something about that, so it isn't tried over and over.
    @Test func restsWhenTheSignInHasEnded() async throws {
        try await routes.signIn()
        box.problem.withLock { $0 = .signIn }
        routes.isInFront = true
        try routes.publish(offer(), of: UUID())
        try await until { routes.problem == .signIn && !routes.isBusy }
        let last = asked.count
        try await Task.sleep(for: .milliseconds(400))
        #expect(asked.count == last && !routes.isSignedIn)
    }

    /// Each time tells the service that this account is there.
    @Test func asksByItselfOnlyOnceHowTheyStand() async throws {
        try await routes.signIn()
        try routes.publish(offer(), of: UUID())
        try await until { routes.mine.first?.state == .waiting }
        for _ in 0..<3 {
            routes.cameToFront()
            try await until { !routes.isBusy }
        }
        #expect(asked.count { $0 == "standing" } == 1)
    }

    @Test func aReportedRouteIsGoneAtOnce() async throws {
        let (one, two) = (route("One"), route("Two"))
        try give([one, two])
        routes.cameToFront()
        try await until { routes.others.all.count == 2 && !routes.isBusy }
        box.problem.withLock { $0 = .noConnection }
        try routes.report(one.id, for: .danger)
        #expect(routes.others.all.map(\.id) == [two.id])
        await routes.open()
        #expect(routes.others.all.map(\.id) == [two.id])
        try await until { asked.contains("report \(one.id) danger") }
    }

    @Test func deletingTheRouteTakesItBack() async throws {
        try await routes.signIn()
        let id = UUID()
        try routes.publish(offer(), of: id)
        try await until { routes.mine.first?.state == .waiting }
        #expect(routes.entry(of: id)?.name == "Evening loop" && routes.entry(of: UUID()) == nil)
        try routes.forget(id) {}
        try await until { routes.mine.isEmpty }
        #expect(asked.last == "take-back")
    }

    /// From the same page, which has worked out only once what others get.
    @Test func canBePublishedAgainAfterItWasTakenBack() async throws {
        try await routes.signIn()
        let (id, offer) = (UUID(), offer())
        for _ in 0..<2 {
            try routes.publish(offer, of: id)
            try await until { routes.mine.map(\.state) == [.waiting] }
            try routes.takeBack(#require(routes.mine.first).id)
            try await until { routes.mine.isEmpty }
        }
        #expect(asked == ["sign-in", "publish", "take-back", "publish", "take-back"])
    }

    /// The list on this iPhone has it until the next one comes. It was never from another hiker.
    @Test func onesOwnRouteIsGoneFromThoseOfOthersOnceItIsTakenBack() async throws {
        try await routes.signIn()
        let (id, offer, other) = (UUID(), offer(), route("Another"))
        try routes.publish(offer, of: id)
        try await until { routes.mine.map(\.state) == [.waiting] }
        let own = try #require(routes.mine.first?.published)
        try give([own, other])
        routes.run(.others)
        try await until { routes.others.all.count == 2 && !routes.isBusy }
        try routes.takeBack(own.id)
        // At no moment it is neither the hiker's own nor left out.
        try await until {
            #expect(routes.isMine(own.id) || routes.others[own.id] == nil)
            return routes.mine.isEmpty
        }
        #expect(routes.others.all.map(\.id) == [other.id])
        await routes.open()
        #expect(routes.others.all.map(\.id) == [other.id])
    }

    /// Reading a long list takes a while, and what comes of it was right when it began.
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func onesOwnRouteDoesNotComeBackWithASlowRead(hasNewList: Bool) async throws {
        try await routes.signIn()
        try routes.publish(offer(), of: UUID())
        try await until { routes.mine.map(\.state) == [.waiting] && !routes.isBusy }
        let (own, other) = (try #require(routes.mine.first?.published), route("Another"))
        try give([own, other])
        let shelf = RouteShelf(folder: folder, keys: [key])
        try shelf.take(box.given.withLock { $0 })
        // It has read everything, and isn't on the screen yet.
        let (isRead, hasRead) = AsyncStream.makeStream(of: Int.self)
        let (goOn, mayGoOn) = AsyncStream.makeStream(of: Void.self)
        routes.readShelf = { shelf in
            let found = RouteFinder(shelf.routes())
            hasRead.yield(found.all.count)
            for await _ in goOn { break }
            return found
        }
        let slow = Task { await routes.open() }
        for await count in isRead {
            #expect(count == 2)
            break
        }
        try routes.takeBack(own.id)
        try await until { routes.mine.isEmpty && !routes.isBusy }
        // The newest one doesn't have it any more, so this iPhone forgets that it was left out.
        if hasNewList {
            try give([other])
            try shelf.take(box.given.withLock { $0 })
        }
        #expect(shelf.leftOut == (hasNewList ? [] : [own.id]))
        mayGoOn.yield()
        await slow.value
        #expect(routes.others.all.map(\.id) == [other.id])
    }

    /// The question before promises that others don't get it any more.
    @Test func aRouteStaysWhenTakingItBackCannotBeWrittenDown() async throws {
        let isFull = Mutex(true)
        var parts = HikerRoutes.parts(in: folder, keys: [key], box: box, safe: safe, signIn: Apple())
        parts.mine.disk.willWrite = { if isFull.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) } }
        let store = RouteStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let hikers = HikerRoutes(parts)
        hikers.mayConnect = { true }
        let own = Route(name: "Evening loop", savedAt: 1, line: places)
        try store.save(own)
        isFull.withLock { $0 = false }
        try await hikers.signIn()
        try hikers.publish(offer(), of: own.id)
        try await until { hikers.mine.map(\.state) == [.waiting] && !hikers.isBusy }
        hikers.mayConnect = { false }
        isFull.withLock { $0 = true }

        #expect(throws: HikerRoutes.StillThere.self) { try hikers.forget(own.id) { try store.delete(own) } }
        #expect(store.all().map(\.id) == [own.id] && hikers.mine.map(\.state) == [.waiting])
        isFull.withLock { $0 = false }
        try hikers.forget(own.id) { try store.delete(own) }
        #expect(store.all().isEmpty && hikers.mine.map(\.state) == [.takingBack])
    }

    /// Nobody has it, so nothing waits for a connection or a sign-in.
    @Test func whatNeverLeftIsGoneWithItsRoute() throws {
        routes.mayConnect = { false }
        let id = UUID()
        try routes.publish(offer(), of: id)
        try routes.forget(id) {}
        #expect(routes.mine.isEmpty && asked.isEmpty)
    }

    /// Not here either.
    @Test func aDeletionWithoutAnAnswerClaimsNothing() async throws {
        try await routes.signIn()
        try routes.publish(offer(), of: UUID())
        try await until { routes.mine.map(\.state) == [.waiting] }
        box.problem.withLock { $0 = .notNow }
        await #expect(throws: RouteBoxProblem.notNow) { try await routes.deleteAccount() }
        #expect(routes.isLeaving && routes.mine.map(routes.short) == ["Not known"])
        // One that never left isn't published, and that is known.
        box.problem.withLock { $0 = nil }
        try await routes.signIn()
        box.problem.withLock { $0 = .noConnection }
        try routes.publish(offer("Another"), of: UUID())
        try await until { asked.last == "publish" && !routes.isBusy }
        box.problem.withLock { $0 = .notNow }
        await #expect(throws: RouteBoxProblem.notNow) { try await routes.deleteAccount() }
        #expect(routes.mine.map(routes.short) == ["Not known", "Not published"])
        #expect(routes.mine.last?.state.why?.hasPrefix("It isn’t published.") == true)
        box.problem.withLock { $0 = nil }
        _ = try await routes.deleteAccount()
        #expect(!routes.isLeaving && routes.mine.isEmpty)
    }

    /// Apple's page can be open when a hike begins on the watch.
    @Test func aHikeThatBeginsMeanwhileStopsTheSignIn() async throws {
        let isOnAHike = Mutex(false)
        var parts = HikerRoutes.parts(in: folder, keys: [], box: box, safe: safe, signIn: Apple())
        parts.signIn = Apple(meanwhile: { isOnAHike.withLock { $0 = true } })
        let routes = HikerRoutes(parts)
        routes.mayConnect = { !isOnAHike.withLock { $0 } }
        await #expect(throws: RouteBoxProblem.stopped) { try await routes.signIn() }
        isOnAHike.withLock { $0 = false }
        await #expect(throws: RouteBoxProblem.stopped) { _ = try await routes.deleteAccount() }
        #expect(asked.isEmpty)
    }

    @Test func deletesTheAccount() async throws {
        try await routes.signIn()
        try routes.publish(offer(), of: UUID())
        try await until { routes.mine.first?.state == .waiting }
        #expect(try await !routes.deleteAccount())
        #expect(routes.mine.isEmpty && !routes.isSignedIn)
    }

    /// The service would delete the other one, and here it would look as if it were this one.
    @Test func deletesNoOtherAccount() async throws {
        try await routes.signIn()
        try routes.publish(offer(), of: UUID())
        try await until { routes.mine.first?.state == .waiting }
        var parts = HikerRoutes.parts(in: folder, keys: [], box: box, safe: safe, signIn: Apple())
        parts.signIn = Apple(user: "b")
        let other = HikerRoutes(parts)
        other.mayConnect = { true }
        await #expect(throws: HikerRoutes.AnotherAccount.self) { _ = try await other.deleteAccount() }
        #expect(other.isSignedIn && !other.isLeaving && other.mine.map(\.state) == [.waiting])
        #expect(!asked.contains("delete"))
    }

    /// The answer for one account says nothing about what was published with another.
    @Test func whatWasPublishedWithAnotherAccountIsNotForgotten() async throws {
        try await routes.signIn()
        let id = UUID()
        try routes.publish(offer(), of: id)
        try await until { routes.mine.first?.state == .waiting && !routes.isBusy }
        let other = HikerRoutes(
            HikerRoutes.parts(in: folder, keys: [], box: box, safe: safe, signIn: Apple(user: "b")),
            pause: .milliseconds(100))
        other.mayConnect = { true }
        other.isInFront = true
        try await other.signIn()
        let entry = try #require(other.entry(of: id))
        #expect(other.isOfAnother(entry) && other.short(entry) == "Not known" && !other.needsOtherAccount)
        // By itself it doesn't even ask about that one.
        other.cameToFront()
        try await until { !other.isBusy }
        #expect(!asked.contains("standing"))
        other.run(.standing)
        try await until { asked.contains("standing") && !other.isBusy }
        #expect(other.mine == [entry])

        try other.takeBack(entry.id)
        try await until { !other.isBusy }
        try await Task.sleep(for: .milliseconds(300))
        #expect(other.mine.map(other.short) == ["Taking it back"] && other.needsOtherAccount && other.problem == nil)
        #expect(!asked.contains("take-back"))
        #expect(PublishWords.ofAnother(.takingBack) != PublishWords.ofAnother(.waiting))
        try await routes.signIn()
        routes.run()
        try await until { routes.mine.isEmpty }
        #expect(asked.last == "take-back" && !routes.needsOtherAccount)
    }

    /// From before it was kept with which account it was published. Nothing that was known then counts any more.
    @Test func howOneOfAnUnknownAccountStandsIsNotKnown() async throws {
        try await routes.signIn()
        let id = UUID()
        try routes.publish(offer(), of: id)
        try await until { routes.mine.first?.state == .waiting && !routes.isBusy }
        let file = folder.appending(path: "mine.json")
        var all = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var entry = try #require((all["entries"] as? [[String: Any]])?.first)
        #expect(entry.removeValue(forKey: "account") != nil)
        (entry["state"], all["entries"]) = ("published", [entry])
        try JSONSerialization.data(withJSONObject: all).write(to: file)
        routes.look()
        let old = try #require(routes.entry(of: id))
        #expect(routes.short(old) == "Not known" && routes.whyNotKnown(old) == PublishWords.ofUnknown)
        // This account doesn't have it. That doesn't say that it's gone.
        routes.run(.standing)
        try await until { asked.contains("standing") && !routes.isBusy }
        #expect(routes.mine == [old])

        box.notTheirs.withLock { $0 = [old.id] }
        try routes.takeBack(old.id)
        try await until { routes.needsOtherAccount && !routes.isBusy }
        #expect(routes.mine.first.flatMap(routes.whyNotKnown) == PublishWords.ofAnother(.takingBack))
        // The right one.
        box.notTheirs.withLock { $0 = [] }
        try safe.keep(AccountSession(key: "session", account: "another"))
        routes.run()
        try await until { routes.mine.isEmpty }
    }

    @Test func theAccountThatHasItSaysHowItStands() async throws {
        try await routes.signIn()
        try routes.publish(offer(), of: UUID())
        try await until { routes.mine.first?.state == .waiting && !routes.isBusy }
        let id = try #require(routes.mine.first?.id)
        box.there.withLock { $0 = [id] }
        routes.run(.standing)
        try await until { routes.mine.first?.state == .published && !routes.isBusy }
        #expect(routes.mine.map(routes.short) == ["Published"] && routes.mine.compactMap(routes.whyNotKnown).isEmpty)
    }

    /// Photos can need the folder when there is no route. Without them, signing in leaves nothing behind that wasn't there before.
    @Test func signingInMakesNoFolderWithoutPhotos() async throws {
        try await routes.signIn()
        #expect(routes.isSignedIn && !FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: Words

    @Test func eachReasonHasItsWords() {
        for problem in RouteOffer.Problem.allCases { #expect(problem.words.hasSuffix(".")) }
        let reasons = ["name", "trails", "closed", "private", "double", "other"]
        let words = reasons.compactMap { OfferedRoutes.State.refused($0).why }
        #expect(Set(words).count == reasons.count)
        // One of a newer service.
        #expect(OfferedRoutes.State.refused("new").why == words.last)
        #expect(OfferedRoutes.State.waiting.why == nil)
        #expect(Set(RouteReport.allCases.map(\.rawValue)) == ["closed", "name", "danger", "other"])
        #expect(PublishWords.problem(SignInTrouble.cancelled) == nil)
        #expect(PublishWords.problem(RouteBoxProblem.noConnection) != nil)
    }
}
