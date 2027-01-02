import Foundation
import Observation
import TrailKit

/// What else the same account is for: photos of hikes. It rests, goes on and ends together with the routes.
@MainActor
protocol SameAccount: AnyObject {
    var isInFront: Bool { get set }
    func cameToFront()
    func run()
    func stop()
    /// Nothing of it is on its way while the account is deleted, and nothing of it is left here after that.
    func deleting(_ account: String, _ delete: @escaping @Sendable () async throws -> Bool) async throws -> Bool
}

/// Routes that hikers offer to each other: those of others, which are all on this iPhone, and what became of the hiker's own. Nothing
/// is sent before a tap on "Publish" or "Report", and nothing connects during a hike. share/README.md has the contract.
@MainActor @Observable
final class HikerRoutes {
    /// Everything it works with. Nil while it is switched off, and then it reads, writes and asks for nothing at all.
    struct Parts {
        var mine: OfferedRoutes
        var shelf: RouteShelf
        var publisher: RoutePublisher
        var safe: any SessionSafe
        var signIn: any AppleSignIn
    }

    /// Those of others that may be shown.
    private(set) var others = RouteFinder() { didSet { change += 1 } }
    /// Another number each time they are others.
    private(set) var change = 0
    /// Counts the times that they were read, or that one was hidden.
    @ObservationIgnored private var reading = 0
    private(set) var mine: [OfferedRoutes.Entry] = []
    /// The hiker's own ones that are gone, for as long as the app runs. A list that is being read just then still has them.
    @ObservationIgnored private var gone: Set<PublishedRoute.ID> = []
    /// With which account, as in `SignInProof`.
    private(set) var signedInAs: String?
    var isSignedIn: Bool { signedInAs != nil }
    /// The account was to be deleted, and nobody knows whether that went through.
    private(set) var isLeaving = false
    /// Why something of the hiker's own still waits, or isn't known.
    private(set) var problem: RouteBoxProblem?
    /// How many rounds there are now.
    private var rounds = 0
    var isBusy: Bool { rounds > 0 }
    var isOffered: Bool { parts != nil }
    /// Where the session of the account is.
    var safe: (any SessionSafe)? { parts?.safe }
    @ObservationIgnored weak var other: (any SameAccount)?
    /// Not during a hike, and not before the app knows whether there is one.
    @ObservationIgnored var mayConnect: @MainActor () -> Bool = { false }
    /// Only then it tries again by itself.
    @ObservationIgnored var isInFront = false {
        didSet {
            if !isInFront { next?.cancel() }
            other?.isInFront = isInFront
        }
    }
    /// The next try, while something waits.
    @ObservationIgnored private var next: Task<Void, Never>?
    /// When it last asked by itself how the hiker's own ones stand. Each time tells the service that this account is there.
    @ObservationIgnored private var askedAt = Date.distantPast
    private let pause: Duration
    private let parts: Parts?

    convenience init() {
        #if DEBUG
            let test = TestRouteBox()
            self.init(test?.parts ?? Self.live, pause: test?.pause ?? .seconds(70))
        #else
            self.init(Self.live)
        #endif
    }

    private static var live: Parts? {
        guard PublishedRoutes.isLive else { return nil }
        let folder = URL.applicationSupportDirectory.appending(path: "Published", directoryHint: .isDirectory)
        return parts(in: folder, keys: nil, box: WebRouteBox(), safe: KeychainSafe(), signIn: SignInAtApple())
    }

    init(_ parts: Parts?, pause: Duration = .seconds(70)) {
        (self.parts, self.pause) = (parts, pause)
        look()
    }

    static func parts(
        in folder: URL, keys: [SigningKey]?, box: any RouteBox, safe: any SessionSafe, signIn: any AppleSignIn
    ) -> Parts {
        // The keychain outlives the app. Whoever has deleted TrailGood doesn't expect to be signed in still.
        if !FileManager.default.fileExists(atPath: folder.path) { try? safe.keep(nil) }
        let (mine, shelf) = (OfferedRoutes(folder: folder), RouteShelf(folder: folder, keys: keys))
        return Parts(
            mine: mine, shelf: shelf, publisher: RoutePublisher(mine: mine, shelf: shelf, box: box, safe: safe),
            safe: safe, signIn: signIn)
    }

    // MARK: Of others

    /// The one to show, unless it is the hiker's own.
    func isMine(_ id: PublishedRoute.ID) -> Bool { mine.contains { $0.id == id } }

    /// Reads what is on this iPhone. Each signature is checked again, so off the main thread.
    func open() async {
        guard let parts else { return }
        reading += 1
        let this = reading
        let read = await readShelf(parts.shelf)
        // A long list takes a while, and meanwhile a newer one can have come, or the hiker has hidden one of these, or taken back an own one.
        guard this == reading else { return }
        gone.formUnion(parts.shelf.leftOut)
        others = read.without(gone)
    }

    /// Tests put something in between.
    @ObservationIgnored var readShelf: @Sendable (RouteShelf) async -> RouteFinder = HikerRoutes.read

    @concurrent
    private static func read(_ shelf: RouteShelf) async -> RouteFinder { RouteFinder(shelf.routes()) }

    /// It is gone from this iPhone at once. Nobody else notices before a person has looked at it.
    func report(_ id: PublishedRoute.ID, for reason: RouteReport) throws {
        guard let parts else { return }
        try parts.shelf.hide(id)
        others = others.without([id])
        // One that is being read right now may still have it, or is a newer one.
        reading += 1
        Task { await open() }
        try parts.mine.report(id, for: reason.rawValue)
        run()
    }

    // MARK: The hiker's own

    func entry(of route: Route.ID) -> OfferedRoutes.Entry? {
        // One that is still being taken back can be there next to the new one.
        mine.last { $0.route == route && $0.state != .takingBack } ?? mine.last { $0.route == route }
    }

    /// How it stands, on a line that leads to its page.
    func short(_ entry: OfferedRoutes.Entry) -> String {
        // Those that are over weren't there any more anyway.
        (isLeaving || isOfAnother(entry) || entry.isOfUnknown) && !entry.state.isOver ? "Not known" : entry.state.short
    }

    /// It was published with another Apple Account than the one that the hiker is signed in with now. So nobody knows how it stands, and it
    /// can't be taken back with this one.
    func isOfAnother(_ entry: OfferedRoutes.Entry) -> Bool {
        if case .notTaken = entry.state { return false }
        return entry.isOfAnother(than: signedInAs)
    }

    /// Something waits until the hiker signs in with the other account.
    var needsOtherAccount: Bool { mine.contains { $0.isWaiting && isOfAnother($0) } }

    /// Why nobody knows here how it stands. Nil when that is known.
    func whyNotKnown(_ entry: OfferedRoutes.Entry) -> String? {
        if isOfAnother(entry) { return PublishWords.ofAnother(entry.state) }
        return entry.isOfUnknown ? PublishWords.ofUnknown : nil
    }

    /// Only with this the service knows whose routes they are. Apple asks the hiker.
    func signIn() async throws {
        guard let parts else { return }
        try await parts.publisher.signIn(try await proof(parts.signIn), mayConnect: isFree)
        if other != nil { try? parts.mine.keepFolder() }
        look()
    }

    /// Something else of the account has gone on, so it isn't to be deleted any more.
    func goesOn() throws {
        try parts?.publisher.goesOn()
        look()
    }

    private func proof(_ signIn: any AppleSignIn) async throws -> SignInProof {
        guard mayConnect() else { throw RouteBoxProblem.notNow }
        // The watch can begin a hike while Apple is asking. The publisher looks again, right before it connects.
        return try await signIn.ask()
    }

    private var isFree: @Sendable () async -> Bool { { @MainActor [mayConnect] in mayConnect() } }

    func publish(_ offer: RouteOffer, of route: Route.ID) throws {
        try parts?.mine.offer(offer.anew, of: route)
        run()
    }

    func takeBack(_ id: PublishedRoute.ID) throws {
        try parts?.mine.takeBack(id)
        run()
    }

    /// The hiker deletes a route of their own, so what others can get of it goes too, as the question before has promised. That is written down
    /// first: without the route, nobody could try it again. When it can't be, the route stays.
    func forget(_ route: Route.ID, delete: () throws -> Void) throws {
        let isThere = entry(of: route) != nil
        do { try parts?.mine.forget(route) } catch { throw StillThere(reason: error.localizedDescription) }
        if isThere { run() }
        try delete()
    }

    struct StillThere: LocalizedError {
        var reason: String
        var errorDescription: String? { "It’s still here, as we couldn’t take it back from other hikers. \(reason)" }
    }

    struct AnotherAccount: LocalizedError {
        var errorDescription: String? {
            "That’s another Apple Account than the one you’re signed in with, so nothing was deleted. Use the one you’re signed in with."
        }
    }

    /// - Returns: Whether Apple has ended the sign-in too.
    func deleteAccount() async throws -> Bool {
        guard let parts else { return true }
        defer { look() }
        let (publisher, proof, isFree) = (parts.publisher, try await proof(parts.signIn), isFree)
        // The service would delete that one, and here it would look as if it were this one.
        if publisher.isOfAnother(proof) { throw AnotherAccount() }
        let delete: @Sendable () async throws -> Bool = {
            try await publisher.deleteAccount(proof, mayConnect: isFree)
        }
        if let other { return try await other.deleting(proof.account, delete) }
        return try await delete()
    }

    // MARK: Rounds

    /// With the other files for the trails, at most once a day.
    func cameToFront() {
        var wish = RoutePublisher.Wish.others
        if mine.contains(where: { $0.state == .waiting && !isOfAnother($0) }),
            !(0..<86_400).contains(Date.now.timeIntervalSince(askedAt))
        {
            wish.insert(.standing)
        }
        run(wish)
        other?.cameToFront()
    }

    /// Tries what waits. Without anything that waits, and without a wish, it connects to nothing.
    func run(_ wish: RoutePublisher.Wish = []) {
        other?.run()
        guard let parts else { return }
        look()
        guard mayConnect() else { return tryLater() }
        next?.cancel()
        rounds += 1
        if wish.contains(.standing) { askedAt = .now }
        Task {
            problem = await parts.publisher.run(wish, mayConnect: isFree)
            rounds -= 1
            look()
            if wish.contains(.others) { await open() }
            tryLater()
        }
    }

    private func tryLater() {
        next?.cancel()
        // Only the hiker can sign in again.
        guard isInFront, problem != .signIn, let parts, (try? parts.mine.isWaiting(as: parts.safe.session)) ?? true
        else { return }
        next = Task { [pause] in
            repeat {
                do { try await Task.sleep(for: pause) } catch { return }
            } while !mayConnect()
            // The app can have been left right after the time was up.
            if !Task.isCancelled { run() }
        }
    }

    /// A hike begins. What is on its way stops at once, and is tried again after the hike.
    func stop() {
        parts?.publisher.stop()
        other?.stop()
    }

    /// When they can't be read now, they are as they were.
    func look() {
        guard let parts else { return }
        let now = (try? parts.mine.entries) ?? mine
        // Before they are missing from the hiker's own.
        gone.formUnion(parts.shelf.leftOut)
        gone.formUnion(Set(mine.map(\.id)).subtracting(now.map(\.id)))
        if others.all.contains(where: { gone.contains($0.id) }) { others = others.without(gone) }
        mine = now
        if let now = try? parts.mine.isLeaving { isLeaving = now }
        signedInAs = parts.safe.session?.account
    }
}

#if DEBUG
    /// A folder in place of the service and of Apple, for UI tests and pictures. What others have published is in `list.json`, signed
    /// with the key of the test. A file named `offline` means that there is no connection, `full` that the service takes nothing now,
    /// `cancel` that the hiker doesn't sign in, and `out` that the session has ended. `user` says which Apple Account it is. What arrives is in `<id>.json`, and
    /// `<id>.state` says what became of it, such as `refused closed`.
    struct TestRouteBox: RouteBox {
        private let folder: URL
        private let key: SigningKey?
        /// Between two tries.
        let pause: Duration

        /// Nil when the app wasn't started by a test. One that brings no routes along gets a service that isn't there, so that it never
        /// needs a connection.
        init?() {
            let given = ProcessInfo.processInfo.environment
            guard let path = given["ROUTES_TO"] ?? given["TRAILS_ROOT"].map({ "\($0)/../NoRoutes" }) else { return nil }
            folder = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
            key = given["ROUTES_KEY"].flatMap { SigningKey(id: "test", base64: $0) }
            pause = .seconds(given["ROUTES_PAUSE"].flatMap(Double.init) ?? 70)
        }

        @MainActor var parts: HikerRoutes.Parts {
            HikerRoutes.parts(
                in: folder.deletingLastPathComponent().appending(path: "RoutesOnPhone", directoryHint: .isDirectory),
                keys: key.map { [$0] } ?? [], box: self, safe: KeychainSafe(service: "app.trailgood.test"),
                signIn: SignIn(box: self))
        }

        private func url(_ name: String) -> URL { folder.appending(path: name) }
        private func isThere(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }

        private func connect(_ session: String? = nil) throws(RouteBoxProblem) {
            if isThere("offline") { throw .noConnection }
            if isThere("full") { throw .notNow }
            if session != nil, isThere("out") { throw .signIn }
        }

        /// What was asked for, so that a test sees that nothing was.
        private func note(_ what: String) {
            let asked = (try? String(contentsOf: url("asked.txt"), encoding: .utf8)) ?? ""
            try? Data("\(asked)\(what)\n".utf8).write(to: url("asked.txt"))
        }

        func list() async throws(RouteBoxProblem) -> Data {
            note("list")
            try connect()
            guard let list = try? Data(contentsOf: url("list.json")) else { throw .notNow }
            return list
        }

        func signIn(_ proof: SignInProof) async throws(RouteBoxProblem) -> String {
            note("sign-in")
            try connect()
            try? FileManager.default.removeItem(at: url("out"))
            return "session of \(proof.account)"
        }

        func publish(_ route: PublishedRoute, as session: String) async throws(RouteBoxProblem) {
            note("publish")
            try connect(session)
            // As the service does it: never again under the same ID.
            if gone.contains(route.id) { throw .refused }
            do {
                try Data(session.utf8).write(to: url("\(route.id).of"))
                try JSONEncoder().encode(route).write(to: url("\(route.id).json"))
            } catch { throw .notNow }
        }

        /// Of another account the service says nothing, and takes nothing back.
        private func isOf(_ session: String, _ id: PublishedRoute.ID) -> Bool {
            guard let own = try? String(contentsOf: url("\(id).of"), encoding: .utf8) else { return true }
            return own == session
        }

        func takeBack(_ id: PublishedRoute.ID, as session: String) async throws(RouteBoxProblem) {
            note("take-back")
            try connect(session)
            guard isOf(session, id) else { throw .refused }
            for kind in ["json", "state", "of"] { try? FileManager.default.removeItem(at: url("\(id).\(kind)")) }
            try? Data((gone + [id]).joined(separator: "\n").utf8).write(to: url("gone.txt"))
        }

        private var gone: [String] {
            ((try? String(contentsOf: url("gone.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }

        func standing(as session: String) async throws(RouteBoxProblem) -> Standing {
            note("standing")
            try connect(session)
            let routes = arrived.filter { isOf(session, $0.id) }.map { route -> [String: String] in
                let words = (try? String(contentsOf: url("\(route.id).state"), encoding: .utf8))?
                    .split(whereSeparator: \.isWhitespace).map(String.init)
                var now = ["id": route.id, "name": route.name, "state": words?.first ?? "waiting"]
                now["reason"] = words?.dropFirst().first
                return now
            }
            do {
                let answer = try JSONSerialization.data(withJSONObject: ["blocked": false, "routes": routes])
                return try JSONDecoder().decode(Standing.self, from: answer)
            } catch { throw .notNow }
        }

        func report(_ id: PublishedRoute.ID, for reason: String) async throws(RouteBoxProblem) {
            note("report \(id) \(reason)")
            try connect()
        }

        func deleteAccount(_ proof: SignInProof) async throws(RouteBoxProblem) -> Bool {
            note("delete")
            try connect()
            for route in arrived { try? await takeBack(route.id, as: "session of \(proof.account)") }
            return !isThere("apple-is-away")
        }

        private var arrived: [PublishedRoute] {
            let files =
                (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "json" && $0.lastPathComponent != "list.json" }
                .sorted { $0.path < $1.path }
                .compactMap {
                    (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(PublishedRoute.self, from: $0) }
                }
        }

        /// In place of Apple's sheet, which no test can go through.
        private struct SignIn: AppleSignIn {
            let box: TestRouteBox

            func ask() async throws(SignInTrouble) -> SignInProof {
                if box.isThere("cancel") { throw .cancelled }
                let user = (try? String(contentsOf: box.url("user"), encoding: .utf8)) ?? "hiker"
                return SignInProof(token: "token", nonce: .init(), code: "code", user: user)
            }
        }
    }
#endif
