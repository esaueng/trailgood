import CryptoKit
import Foundation
import Synchronization

/// A photo as it goes to the service, and nothing else does. share/README.md, "A photo", has the contract.
public struct PhotoForOthers: Sendable, Hashable, Identifiable {
    public typealias ID = String

    /// By chance, and not the one of the photo on this iPhone.
    public let id: ID
    public var trail: Hike.ID
    /// On the trail, with four decimals.
    public var at: Coordinate
    /// Such as "2026-12".
    public var month: String
    /// A JPEG with nothing in it but the picture.
    public var picture: Data

    public init(
        id: ID = PhotoForOthers.newID(), trail: Hike.ID, at: Coordinate, month: String, picture: Data
    ) {
        (self.id, self.trail, self.at, self.month, self.picture) = (id, trail, PhotoPlace.rounded(at), month, picture)
    }

    public static func newID() -> ID { SymmetricKey(size: .bits128).withUnsafeBytes { $0.hex } }

    /// Whether the service can take it, as far as anybody can tell here.
    public var isComplete: Bool {
        trail.wholeMatch(of: /[a-z0-9\-]{1,100}/) != nil && HikeLine.latitudes.contains(at.latitude)
            && HikeLine.longitudes.contains(at.longitude) && month.wholeMatch(of: /\d{4}-\d\d/) != nil
            && !picture.isEmpty && picture.count <= 1_000_000
    }

    /// - Parameter asked: The number of the text that the hiker has agreed to.
    func body(asked: Int) throws -> Data {
        struct Body: Encodable {
            var format = 1
            var id: String
            var trail: String
            var at: [Double]
            var month: String
            var asked: Int
            var picture: Data
        }
        let coder = JSONEncoder()
        coder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try coder.encode(
            Body(
                id: id, trail: trail, at: [at.latitude, at.longitude], month: month, asked: asked, picture: picture))
    }
}

/// The photos that the hiker has sent for other hikers, and what became of them: one small file and the pictures that still wait, in a
/// folder that isn't in backups. Which photo of which hike one was made of is only known here.
public struct SentPhotos: Sendable {
    public enum State: Sendable, Hashable {
        /// It hasn't left yet, or no answer came.
        case sending
        /// It is there. Neither the check nor a person has said yes yet.
        case waiting
        /// Others get it.
        case published
        /// Somebody has reported it, and nobody at TrailGood has looked yet.
        case hidden
        /// It can't be used, for a reason of share/photos/words.js or another one. A newer service can have more.
        case refused(String)
        /// The service can't take it. Trying the same again would not help.
        case notTaken(Trouble)
        /// The service hasn't heard of that yet.
        case takingBack
    }
    public enum Trouble: String, Sendable, Codable {
        case tooMany, blocked, other
        /// What the hiker has agreed to isn't what holds now.
        case ask
        /// It never left: the hiker has asked for the account to be deleted first.
        case leaving
    }

    public struct Entry: Sendable, Hashable, Identifiable {
        /// Of a photo that was sent from another iPhone, or before TrailGood was deleted here, only this is known.
        public var id: PhotoForOthers.ID
        /// Of which hike and of which photo of it. Nil when that isn't here any more.
        public var hike: HikeRecording.ID?
        public var photo: HikePhoto.ID?
        public var trail: Hike.ID?
        public var at: Coordinate?
        public var month: String?
        /// The number of the text that the hiker has agreed to before.
        var asked: Int?
        public var state: State
        /// The service may have it, as it was asked to take it and didn't say no.
        var mayBeThere = false
        /// With which account it was sent, as in `SignInProof`. Only with that one it can be taken back. Nil when it never left, or isn't known.
        var account: String?

        /// Something is still to be done with it.
        public var isWaiting: Bool { state == .sending || state == .takingBack }

        /// Whether it was sent with another account than this one, which can't know how it stands. False when nobody can tell.
        public func isOfAnother(than account: String?) -> Bool {
            guard let own = self.account, let account else { return false }
            return own != account
        }
    }

    /// One that the hiker wants to send.
    public struct Offer: Sendable {
        public var photo: PhotoForOthers
        /// So that the hiker knows later which one it was.
        public var small: Data?
        public var of: HikePhoto.ID
        public var hike: HikeRecording.ID

        public init(_ photo: PhotoForOthers, small: Data?, of: HikePhoto.ID, hike: HikeRecording.ID) {
            (self.photo, self.small, self.of, self.hike) = (photo, small, of, hike)
        }
    }

    public enum Problem: Error { case notAgreed }

    fileprivate struct File: Codable, Equatable {
        /// The number of the text that the hiker has said yes to. Nil before that.
        var agreed: Int?
        var entries: [Entry] = []
        /// It was damaged. So there can be photos at the service of which nobody knows here which photo of which hike they are.
        var isLost: Bool?
        /// The hiker has removed a photo or a hike since then, and others may still have something of it.
        var takesBackUnknown: Bool?
    }

    /// Looking at the file and changing it is one step.
    private static let changes = Mutex(())
    private let folder: URL
    private var file: URL { folder.appending(path: "sent.json") }
    /// The number of the text that holds now.
    private let asked: Int
    var disk = Disk()

    public init(folder: URL, asked: Int = HikerPhotos.asked) { (self.folder, self.asked) = (folder, asked) }

    /// Throws when it can't be read now, such as on a locked iPhone.
    public var entries: [Entry] { get throws { try Self.changes.withLock { _ in try read().entries } } }

    /// Those that something is still to be done with. With a session only those that can be done with that one.
    func waiting(as session: AccountSession?) throws -> [Entry] {
        try entries.filter {
            $0.isWaiting && (session == nil || !$0.isOfAnother(than: session?.account))
        }
    }
    public func isWaiting(as session: AccountSession? = nil) throws -> Bool {
        try !waiting(as: session).isEmpty || takesBackUnknown
    }

    /// The list of what was sent was damaged. So when the hiker removes a photo or a hike, nobody can tell which of those that others have
    /// it is, and all of them are taken back.
    public var isLost: Bool { get throws { try Self.changes.withLock { _ in try read().isLost == true } } }
    /// That has to be done, and first the service has to say which ones there are.
    public var takesBackUnknown: Bool {
        get throws { try Self.changes.withLock { _ in try read().takesBackUnknown == true } }
    }

    /// Whether the hiker has said yes to what holds now. Nothing goes before that.
    public var isAgreed: Bool { get throws { try Self.changes.withLock { _ in try read().agreed == asked } } }

    /// A small picture of one that was sent from here.
    public func small(_ id: PhotoForOthers.ID) -> URL { folder.appending(path: "\(id)-small.jpg") }
    private func picture(_ id: PhotoForOthers.ID) -> URL { folder.appending(path: "\(id).jpg") }

    // MARK: What the hiker does

    /// The hiker has said yes to the text with that number.
    public func agree() throws { try change { $0.agreed = asked } }

    /// The hiker has tapped "Send". One that is there already, or on its way, isn't taken a second time.
    ///
    /// - Returns: How many go.
    @discardableResult
    public func send(_ offers: [Offer]) throws -> Int {
        try change { file in
            guard file.agreed == asked else { throw Problem.notAgreed }
            var count = 0
            var written: [URL] = []
            do {
                for offer in offers where offer.photo.isComplete {
                    let old = file.entries.filter { $0.photo == offer.of }
                    guard old.allSatisfy(\.state.isOver) else { continue }
                    try prepare()
                    // The pictures first: an entry without one could never leave.
                    written.append(picture(offer.photo.id))
                    try disk.write(offer.photo.picture, to: picture(offer.photo.id))
                    if let small = offer.small {
                        written.append(self.small(offer.photo.id))
                        try disk.write(small, to: self.small(offer.photo.id))
                    }
                    // One that wasn't used can still be there, and goes for the new one.
                    for entry in old { file.letGo(entry.id) }
                    file.entries.append(
                        Entry(
                            id: offer.photo.id, hike: offer.hike, photo: offer.of, trail: offer.photo.trail,
                            at: offer.photo.at, month: offer.photo.month, asked: asked, state: .sending))
                    count += 1
                }
            } catch {
                for url in written { try? disk.remove(url) }
                throw error
            }
            return count
        }
    }

    public func takeBack(_ id: PhotoForOthers.ID) throws { try change { $0.letGo(id) } }

    /// The hiker removes this photo from its hike. What others have of it goes too.
    public func forget(photo: HikePhoto.ID) throws { try forget { $0.photo == photo } }

    /// These hikes are about to be deleted. What others have of their photos goes too.
    public func forget(hikes isToGo: (HikeRecording.ID) -> Bool) throws { try forget { $0.hike.map(isToGo) == true } }

    private func forget(_ isToGo: (Entry) -> Bool) throws {
        try change { file in
            // It can be one that isn't known any more. Better too many go than one that the hiker has deleted stays.
            if file.isLost == true { file.takesBackUnknown = true }
            for entry in file.entries where isToGo(entry) {
                file.letGo(entry.id)
                for index in file.entries.indices where file.entries[index].id == entry.id {
                    (file.entries[index].hike, file.entries[index].photo) = (nil, nil)
                }
            }
        }
    }

    // MARK: What the service says

    /// The one to send now with what the hiker has agreed to, and whether it may be there already. That it may be there from now on, and with
    /// which account, is written down first, as no answer may ever come. Nil when the hiker has changed their mind, or has to be asked again.
    func sendNow(
        _ id: PhotoForOthers.ID, as account: String
    ) throws -> (photo: PhotoForOthers, asked: Int, mayBeThere: Bool)? {
        try change { file in
            guard
                let index = file.entries.firstIndex(where: {
                    $0.id == id && $0.state == .sending && !$0.isOfAnother(than: account)
                })
            else { return nil }
            let entry = file.entries[index]
            guard let agreed = entry.asked, agreed == asked, file.agreed == asked else {
                file.entries[index].state = .notTaken(.ask)
                return nil
            }
            let data: Data
            do { data = try Data(contentsOf: picture(id)) } catch CocoaError.fileReadNoSuchFile { data = Data() }
            guard !data.isEmpty, let trail = entry.trail, let at = entry.at, let month = entry.month else {
                file.entries[index].state = .notTaken(.other)
                return nil
            }
            (file.entries[index].mayBeThere, file.entries[index].account) = (true, account)
            return (
                PhotoForOthers(id: id, trail: trail, at: at, month: month, picture: data), agreed, entry.mayBeThere
            )
        }
    }

    /// This try has brought nothing there: it didn't leave, or the service has said no. One before it can have.
    func hasNotArrived(_ id: PhotoForOthers.ID, mayBeThere: Bool) throws {
        try change { file in
            for index in file.entries.indices where file.entries[index].id == id {
                file.entries[index].mayBeThere = mayBeThere
                // So it can go with any account.
                if !mayBeThere { file.entries[index].account = nil }
            }
        }
    }

    func became(_ id: PhotoForOthers.ID, _ state: State) throws {
        try change { file in
            // Taken back meanwhile, it still has to be taken back there.
            for index in file.entries.indices
            where file.entries[index].id == id && file.entries[index].state == .sending {
                file.entries[index].state = state
            }
        }
    }

    /// The service has said that of one, and would say it of each of this account. So the others stay here too.
    func allStay(_ trouble: Trouble, of account: String) throws {
        try change { file in
            if trouble == .ask { file.agreed = nil }
            file.stay(trouble, of: account)
        }
    }

    func isGone(_ id: PhotoForOthers.ID) throws { try change { $0.entries.removeAll { $0.id == id } } }

    /// How those of this account stand. What the service doesn't have isn't shown to anybody, whatever was known here. It says nothing about
    /// those that were sent with another account.
    func take(_ standing: PhotoStanding, of account: String) throws {
        // It says nothing about photos while the service for them is switched off. That doesn't mean that they are gone.
        guard let photos = standing.photos else { return }
        try change { file in
            for now in photos {
                if let index = file.entries.firstIndex(where: { $0.id == now.id }) {
                    file.entries[index].account = account
                    if file.entries[index].state != .takingBack { file.entries[index].state = now.known }
                } else {
                    file.entries.append(Entry(id: now.id, state: now.known, account: account))
                }
            }
            let there = Set(photos.map(\.id))
            file.entries.removeAll { $0.account == account && $0.state.isKnownThere && !there.contains($0.id) }
            if standing.blocked == true { file.stay(.blocked, of: account) }
            if file.takesBackUnknown == true {
                for entry in file.entries where entry.photo == nil && !entry.isOfAnother(than: account) {
                    file.letGo(entry.id)
                }
                (file.isLost, file.takesBackUnknown) = (nil, nil)
            }
        }
    }

    /// Whoever wants the account deleted doesn't want to send what still waits, whatever comes of the deletion. As for routes: what may
    /// be there is taken back, and the rest only goes when the hiker sends it again.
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

    /// The account is deleted, and all of its photos with it. Whoever sends one after that is asked again.
    func forgetAll(of account: String) throws {
        try change { file in file = File(entries: file.entries.filter { $0.isOfAnother(than: account) }) }
    }

    // MARK: The file

    private func read() throws -> File {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return File() }
        // A damaged one can't be mended. The service still knows which photos there are, but not of which hikes.
        return (try? JSONDecoder().decode(File.self, from: data)) ?? File(isLost: true)
    }

    private func prepare() throws {
        try disk.makeFolder(folder)
        try disk.excludeFromBackups(folder)
    }

    private func change<Result>(_ change: (inout File) throws -> Result) throws -> Result {
        try Self.changes.withLock { _ in
            var file = try read()
            let before = file
            let result = try change(&file)
            if file != before {
                try prepare()
                try disk.write(JSONEncoder().encode(file), to: self.file)
                // Nobody needs the large one once it has left or stays here, and nothing of one that is gone.
                let (large, small) = (Set(file.large), Set(file.entries.map(\.id)))
                for id in before.large where !large.contains(id) { try? disk.remove(picture(id)) }
                for id in before.entries.map(\.id) where !small.contains(id) { try? disk.remove(self.small(id)) }
            }
            return result
        }
    }

    /// Removes the pictures that no entry has, as when the app was closed in the middle of it.
    public func tidy() {
        Self.changes.withLock { _ in
            guard let file = try? read() else { return }
            let wanted = Set(
                [self.file] + file.large.map(picture) + file.entries.map { small($0.id) }
            ).map(\.lastPathComponent)
            for url in disk.contents(of: folder) where !wanted.contains(url.lastPathComponent) {
                // The service can still say which ones these are, and then the hiker sees them.
                if file.isLost == true, url.lastPathComponent.hasSuffix("-small.jpg") { continue }
                try? disk.remove(url)
            }
        }
    }
}

extension SentPhotos.File {
    /// Those whose whole picture still has to go.
    fileprivate var large: [PhotoForOthers.ID] { entries.filter { $0.state == .sending }.map(\.id) }

    /// What waits to be sent to this account isn't sent.
    fileprivate mutating func stay(_ trouble: SentPhotos.Trouble, of account: String) {
        for index in entries.indices
        where entries[index].state == .sending && !entries[index].isOfAnother(than: account) {
            entries[index].state = .notTaken(trouble)
        }
    }

    /// One that may be there has to be taken back. Anything else never left, and is simply forgotten.
    fileprivate mutating func letGo(_ id: PhotoForOthers.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        if entries[index].mayBeThere || entries[index].state.isKnownThere || entries[index].state == .takingBack {
            entries[index].state = .takingBack
        } else {
            entries.remove(at: index)
        }
    }
}

extension SentPhotos.File {
    private enum Key: CodingKey { case agreed, entries, isLost, takesBackUnknown }

    /// Whatever can still be read of it. Of a photo that can't be read its ID is enough to take it back.
    init(from decoder: any Decoder) throws {
        struct Lenient: Decodable {
            struct Name: Decodable { var id: PhotoForOthers.ID }
            var entry: SentPhotos.Entry?
            var isWhole = true
            init(from decoder: any Decoder) throws {
                do { entry = try SentPhotos.Entry(from: decoder) } catch {
                    entry = (try? Name(from: decoder)).map { SentPhotos.Entry(id: $0.id, state: .waiting) }
                    isWhole = false
                }
            }
        }
        let values = try decoder.container(keyedBy: Key.self)
        let all = try values.decode([Lenient].self, forKey: .entries)
        entries = all.compactMap(\.entry)
        // Then they are asked again.
        agreed = try? values.decodeIfPresent(Int.self, forKey: .agreed)
        takesBackUnknown = try? values.decodeIfPresent(Bool.self, forKey: .takesBackUnknown)
        isLost = all.allSatisfy(\.isWhole) ? try? values.decodeIfPresent(Bool.self, forKey: .isLost) : true
    }
}

extension SentPhotos.State {
    /// The service has it, as far as is known here.
    fileprivate var isKnownThere: Bool {
        switch self {
        case .waiting, .published, .hidden, .refused: true
        case .sending, .takingBack, .notTaken: false
        }
    }

    /// Nobody will get it, so the same photo can be sent again.
    public var isOver: Bool {
        switch self {
        case .refused, .notTaken, .takingBack: true
        case .sending, .waiting, .published, .hidden: false
        }
    }
}

extension SentPhotos.Entry: Codable {
    private enum Key: CodingKey { case id, hike, photo, trail, at, month, asked, state, reason, mayBeThere, account }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        id = try values.decode(String.self, forKey: .id)
        hike = try values.decodeIfPresent(UUID.self, forKey: .hike)
        photo = try values.decodeIfPresent(UUID.self, forKey: .photo)
        trail = try values.decodeIfPresent(String.self, forKey: .trail)
        at = try values.decodeIfPresent(Coordinate.self, forKey: .at)
        month = try values.decodeIfPresent(String.self, forKey: .month)
        asked = try values.decodeIfPresent(Int.self, forKey: .asked)
        mayBeThere = try values.decodeIfPresent(Bool.self, forKey: .mayBeThere) ?? false
        account = try values.decodeIfPresent(String.self, forKey: .account)
        let reason = try values.decodeIfPresent(String.self, forKey: .reason) ?? ""
        state =
            switch try values.decode(String.self, forKey: .state) {
            case "sending": .sending
            case "published": .published
            case "hidden": .hidden
            case "refused": .refused(reason)
            case "notTaken": .notTaken(.init(rawValue: reason) ?? .other)
            case "takingBack": .takingBack
            default: .waiting
            }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(id, forKey: .id)
        try values.encodeIfPresent(hike, forKey: .hike)
        try values.encodeIfPresent(photo, forKey: .photo)
        try values.encodeIfPresent(trail, forKey: .trail)
        try values.encodeIfPresent(at, forKey: .at)
        try values.encodeIfPresent(month, forKey: .month)
        try values.encodeIfPresent(asked, forKey: .asked)
        if mayBeThere { try values.encode(true, forKey: .mayBeThere) }
        try values.encodeIfPresent(account, forKey: .account)
        let (word, reason): (String, String?) =
            switch state {
            case .sending: ("sending", nil)
            case .waiting: ("waiting", nil)
            case .published: ("published", nil)
            case .hidden: ("hidden", nil)
            case .refused(let reason): ("refused", reason)
            case .notTaken(let trouble): ("notTaken", trouble.rawValue)
            case .takingBack: ("takingBack", nil)
            }
        try values.encode(word, forKey: .state)
        try values.encodeIfPresent(reason, forKey: .reason)
    }
}

/// How the photos of an account stand, as the service says it. Words that this app doesn't know are left aside.
public struct PhotoStanding: Sendable, Decodable {
    struct One: Sendable, Decodable {
        var id: PhotoForOthers.ID
        var state: String
        var reason: String?

        var known: SentPhotos.State {
            switch state {
            case "published": .published
            case "hidden": .hidden
            case "refused": .refused(reason ?? "other")
            default: .waiting
            }
        }
    }
    var blocked: Bool?
    /// Nil while the service for photos is switched off.
    var photos: [One]?
}
