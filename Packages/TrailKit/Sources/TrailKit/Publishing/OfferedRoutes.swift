import Foundation
import Synchronization

/// The routes that the hiker has offered to others, and what became of them: one small file, in a folder that isn't in backups. The routes
/// themselves know nothing of it.
public struct OfferedRoutes: Sendable {
    public enum State: Sendable, Hashable {
        /// It hasn't left yet, or no answer came.
        case sending
        /// It is there, and nobody has looked at it yet.
        case waiting
        case published
        /// A person at TrailGood doesn't use it, for a reason of README.md, "How it stands". A newer service can have others.
        case refused(String)
        /// The service can't take it. Trying the same again would not help.
        case notTaken(Trouble)
        /// The service hasn't heard of that yet.
        case takingBack
    }
    public enum Trouble: String, Sendable, Codable {
        case tooMany, blocked, other
        /// It never left: the hiker has asked for the account to be deleted first.
        case leaving
    }

    public struct Entry: Sendable, Hashable, Identifiable {
        /// Of a route that was published from another iPhone, or before TrailGood was deleted here, only the name is known, if that.
        public var id: PublishedRoute.ID
        public var name: String
        /// Which of the hiker's own routes it was made of. Nil when that isn't here any more.
        public var route: Route.ID?
        public var state: State
        /// What was sent, or is to be.
        public var published: PublishedRoute?
        /// The service may have it, as it was asked to take it and didn't say no.
        var mayBeThere = false
        /// With which account it was sent, as in `SignInProof`. Only with that one it can be taken back. Nil when it never left, and for one from
        /// before that was kept.
        var account: String?
        /// The accounts of which the service has said that it isn't theirs. Any other may be the right one.
        var notOf: Set<String> = []

        /// Something is still to be done with it.
        public var isWaiting: Bool { state == .sending || state == .takingBack }

        /// Whether it was sent with another account than this one, which can't know how it stands. False when nobody can tell.
        public func isOfAnother(than account: String?) -> Bool {
            guard let account else { return false }
            return self.account.map { $0 != account } ?? notOf.contains(account)
        }

        /// It should be there, and nobody knows with which account it was sent. So what was known of it may have changed long ago.
        public var isOfUnknown: Bool { account == nil && (state == .waiting || state == .published) }

        /// Whether it is, or may be, still there when this account is deleted.
        fileprivate func outlives(_ account: String) -> Bool {
            self.account.map { $0 != account } ?? (state.isKnownThere || state == .takingBack)
        }
    }

    fileprivate struct File: Codable, Equatable {
        var entries: [Entry] = []
        /// What was reported and hasn't left yet.
        var reports: [Report] = []
        /// The hiker has asked for the account to be deleted, and nobody knows whether that went through.
        var isLeaving: Bool?
    }
    struct Report: Codable, Hashable {
        var id: PublishedRoute.ID
        var reason: String
    }

    /// Looking at the file and changing it is one step.
    private static let changes = Mutex(())
    private let folder: URL
    private var file: URL { folder.appending(path: "mine.json") }
    var disk = Disk()

    public init(folder: URL) { self.folder = folder }

    /// Throws when it can't be read now, such as on a locked iPhone.
    public var entries: [Entry] { get throws { try Self.changes.withLock { _ in try read().entries } } }
    var reports: [Report] { get throws { try Self.changes.withLock { _ in try read().reports } } }

    /// With a session only what can be done with that one. What was reported needs none.
    public func isWaiting(as session: AccountSession? = nil) throws -> Bool {
        try Self.changes.withLock { _ in
            let file = try read()
            return !file.reports.isEmpty
                || file.entries.contains { $0.isWaiting && (session == nil || !$0.isOfAnother(than: session?.account)) }
        }
    }

    /// Whether the account was to be deleted, and that didn't finish.
    public var isLeaving: Bool { get throws { try Self.changes.withLock { _ in try read().isLeaving == true } } }

    // MARK: What the hiker does

    /// The hiker has tapped "Publish". False when that route is offered already.
    @discardableResult
    public func offer(_ offer: RouteOffer, of route: Route.ID) throws -> Bool {
        guard offer.problem == nil else { return false }
        return try change { file in
            let old = file.entries.filter { $0.route == route }
            // One that wasn't used is still there, and is taken back for the new one.
            guard old.allSatisfy(\.state.isOver) else { return false }
            for entry in old { file.letGo(entry.id) }
            // Whoever publishes again wants the account.
            file.isLeaving = nil
            file.entries.append(
                Entry(
                    id: offer.route.id, name: offer.route.name, route: route, state: .sending, published: offer.route))
            return true
        }
    }

    public func takeBack(_ id: PublishedRoute.ID) throws { try change { $0.letGo(id) } }

    /// The hiker's own route is deleted here. What others have of it goes too.
    public func forget(_ route: Route.ID) throws {
        try change { file in
            for entry in file.entries where entry.route == route { file.letGo(entry.id) }
            for index in file.entries.indices where file.entries[index].route == route {
                file.entries[index].route = nil
            }
        }
    }

    public func report(_ id: PublishedRoute.ID, for reason: String) throws {
        try change { file in
            let report = Report(id: id, reason: reason)
            if !file.reports.contains(report) { file.reports.append(report) }
        }
    }

    // MARK: What the service says

    /// The one to send now, as it was before. That it may be there, and with which account, is written down first, as no answer may ever come. Nil
    /// when the hiker has changed their mind.
    func sendNow(_ id: PublishedRoute.ID, as account: String) throws -> Entry? {
        try change { file in
            guard let index = file.entries.firstIndex(where: { $0.id == id && $0.state == .sending }) else {
                return nil
            }
            defer { (file.entries[index].mayBeThere, file.entries[index].account) = (true, account) }
            return file.entries[index]
        }
    }

    /// It didn't leave, or the service has said no.
    func isNotThere(_ id: PublishedRoute.ID) throws {
        try change { file in
            for index in file.entries.indices where file.entries[index].id == id {
                // So it can go with any account.
                (file.entries[index].mayBeThere, file.entries[index].account) = (false, nil)
            }
        }
    }

    func became(_ id: PublishedRoute.ID, _ state: State) throws {
        try change { file in
            // Taken back meanwhile, it still has to be taken back there.
            for index in file.entries.indices
            where file.entries[index].id == id && file.entries[index].state == .sending {
                file.entries[index].state = state
            }
        }
    }

    /// The service has it, and not from this account. Whose it is shows when it can be taken back.
    func isNotOf(_ account: String, _ id: PublishedRoute.ID) throws {
        try change { file in
            for index in file.entries.indices where file.entries[index].id == id {
                file.entries[index].account = nil
                file.entries[index].notOf.insert(account)
            }
        }
    }

    func isGone(_ id: PublishedRoute.ID) throws { try change { $0.entries.removeAll { $0.id == id } } }
    func hasLeft(_ report: Report) throws { try change { $0.reports.removeAll { $0 == report } } }

    /// Those of this account that the service doesn't have any more.
    func missing(in standing: Standing, of account: String) throws -> [PublishedRoute.ID] {
        try entries.filter { standing.isMissing($0, of: account) }.map(\.id)
    }

    /// How those of this account stand. What the service doesn't have isn't published any more, whatever was known here. It says nothing about
    /// those that were sent with another account, or nobody knows with which.
    func take(_ standing: Standing, of account: String) throws {
        try change { file in
            for now in standing.routes {
                if let index = file.entries.firstIndex(where: { $0.id == now.id }) {
                    (file.entries[index].account, file.entries[index].notOf) = (account, [])
                    if file.entries[index].state != .takingBack { file.entries[index].state = now.known }
                } else {
                    file.entries.append(Entry(id: now.id, name: now.name ?? "", state: now.known, account: account))
                }
            }
            file.entries.removeAll { standing.isMissing($0, of: account) }
            if standing.blocked {
                for index in file.entries.indices
                where file.entries[index].state == .sending && !file.entries[index].isOfAnother(than: account) {
                    file.entries[index].state = .notTaken(.blocked)
                }
            }
        }
    }

    /// Whoever wants the account deleted doesn't want to publish what still waits, whatever comes of the deletion. What never left only goes when
    /// the hiker taps "Publish" again. What may be there is taken back: sending it again would publish it after all, if the account was deleted
    /// and nobody heard of it.
    func stopSending(to account: String) throws {
        try change { file in
            for entry in file.entries where entry.state == .sending && !entry.isOfAnother(than: account) {
                if entry.mayBeThere {
                    file.letGo(entry.id)
                } else if let index = file.entries.firstIndex(of: entry) {
                    file.entries[index].state = .notTaken(.leaving)
                }
            }
        }
    }

    /// Before the service is asked to delete the account, as its answer may never come.
    func isToLeave(_ isLeaving: Bool) throws { try change { $0.isLeaving = isLeaving ? true : nil } }

    /// Without the folder, the next start would take the session for one from before TrailGood was deleted here. Whoever has only sent
    /// photos has no route in it.
    public func keepFolder() throws {
        try disk.makeFolder(folder)
        try disk.excludeFromBackups(folder)
    }

    /// The account is deleted, and all of its routes with it. What was reported goes all the same: nobody needs an account for that.
    func forgetAll(of account: String) throws {
        try change { ($0.entries, $0.isLeaving) = ($0.entries.filter { $0.outlives(account) }, nil) }
    }

    // MARK: The file

    private func read() throws -> File {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return File() }
        // A damaged one can't be mended. The service still knows which routes there are.
        return (try? JSONDecoder().decode(File.self, from: data)) ?? File()
    }

    private func change<Result>(_ change: (inout File) throws -> Result) throws -> Result {
        try Self.changes.withLock { _ in
            var file = try read()
            let before = file
            let result = try change(&file)
            if file != before {
                try disk.makeFolder(folder)
                try disk.excludeFromBackups(folder)
                try disk.write(JSONEncoder().encode(file), to: self.file)
            }
            return result
        }
    }
}

extension OfferedRoutes.File {
    /// One that may be there has to be taken back. Anything else is simply forgotten.
    fileprivate mutating func letGo(_ id: PublishedRoute.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        switch entries[index].state {
        case .notTaken: entries.remove(at: index)
        case .sending where !entries[index].mayBeThere: entries.remove(at: index)
        default: entries[index].state = .takingBack
        }
    }
}

extension OfferedRoutes.State {
    /// The service has it, as far as is known here.
    fileprivate var isKnownThere: Bool {
        switch self {
        case .waiting, .published, .refused: true
        case .sending, .takingBack, .notTaken: false
        }
    }

    /// Nobody will get it, so the same route can be offered again.
    public var isOver: Bool {
        switch self {
        case .refused, .notTaken, .takingBack: true
        case .sending, .waiting, .published: false
        }
    }
}

extension OfferedRoutes.Entry: Codable {
    private enum Key: CodingKey { case id, name, route, state, reason, published, mayBeThere, account, notOf }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        route = try values.decodeIfPresent(UUID.self, forKey: .route)
        published = try values.decodeIfPresent(PublishedRoute.self, forKey: .published)
        mayBeThere = try values.decodeIfPresent(Bool.self, forKey: .mayBeThere) ?? false
        account = try values.decodeIfPresent(String.self, forKey: .account)
        notOf = try values.decodeIfPresent(Set<String>.self, forKey: .notOf) ?? []
        let reason = try values.decodeIfPresent(String.self, forKey: .reason) ?? ""
        state =
            switch try values.decode(String.self, forKey: .state) {
            case "sending": .sending
            case "published": .published
            case "refused": .refused(reason)
            case "notTaken": .notTaken(.init(rawValue: reason) ?? .other)
            case "takingBack": .takingBack
            default: .waiting
            }
        // From before the account was kept. Sent again with another one, it could be there twice, or look as if it had never arrived.
        if state == .sending, mayBeThere, account == nil { state = .waiting }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encodeIfPresent(route, forKey: .route)
        try values.encodeIfPresent(published, forKey: .published)
        if mayBeThere { try values.encode(true, forKey: .mayBeThere) }
        try values.encodeIfPresent(account, forKey: .account)
        if !notOf.isEmpty { try values.encode(notOf, forKey: .notOf) }
        let (word, reason): (String, String?) =
            switch state {
            case .sending: ("sending", nil)
            case .waiting: ("waiting", nil)
            case .published: ("published", nil)
            case .refused(let reason): ("refused", reason)
            case .notTaken(let trouble): ("notTaken", trouble.rawValue)
            case .takingBack: ("takingBack", nil)
            }
        try values.encode(word, forKey: .state)
        try values.encodeIfPresent(reason, forKey: .reason)
    }
}

/// How the routes of an account stand, as the service says it. Words that this app doesn't know are left aside.
public struct Standing: Sendable, Decodable {
    struct One: Sendable, Decodable {
        var id: PublishedRoute.ID
        var name: String?
        var state: String
        var reason: String?

        var known: OfferedRoutes.State {
            switch state {
            case "published": .published
            case "refused": .refused(reason ?? "other")
            default: .waiting
            }
        }
    }
    var blocked: Bool
    var routes: [One]

    /// Whether this one of the account should be there, and isn't.
    fileprivate func isMissing(_ entry: OfferedRoutes.Entry, of account: String) -> Bool {
        entry.state.isKnownThere && entry.account == account && !routes.contains { $0.id == entry.id }
    }
}
