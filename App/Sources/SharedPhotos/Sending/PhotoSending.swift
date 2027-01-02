import CoreGraphics
import Foundation
import Observation
import TrailKit

/// The photos that the hiker has sent for other hikers, and when they go. Nothing is sent before a yes and a tap on "Send", and nothing
/// connects during a hike. The account is the one for routes, `HikerRoutes`. share/README.md has the contract.
@MainActor @Observable
final class PhotoSending: SameAccount {
    /// Everything it works with. Nil while it is switched off, and then it reads, writes and asks for nothing at all.
    struct Parts {
        var sent: SentPhotos
        var sender: PhotoSender
        var finder: any PrivatePartsFinder
    }

    private(set) var entries: [SentPhotos.Entry] = []
    /// The hiker has said yes to what is asked before the first photo.
    private(set) var isAgreed = false
    /// The list on this iPhone was damaged, so nobody knows here which photo of which hike one is.
    private(set) var isLost = false
    /// Something of those has to be taken back, and only the service knows which ones there are.
    private var takesBackUnknown = false
    /// Why something still waits, or isn't known.
    private(set) var problem: SentPhotoProblem?
    private var rounds = 0
    var isBusy: Bool { rounds > 0 }
    var isOffered: Bool { parts != nil }
    /// Only then it tries again by itself.
    @ObservationIgnored var isInFront = false { didSet { if !isInFront { next?.cancel() } } }
    @ObservationIgnored private var next: Task<Void, Never>?
    /// When it last asked by itself how they stand. Each time tells the service that this account is there.
    @ObservationIgnored private var askedAt = Date.distantPast
    private let pause: Duration
    private let parts: Parts?
    let account: HikerRoutes

    convenience init(_ account: HikerRoutes) {
        #if DEBUG
            let test = TestSentPhotoBox()
            self.init(test?.parts(account) ?? Self.live(account), account, pause: test?.pause ?? .seconds(70))
        #else
            self.init(Self.live(account), account)
        #endif
    }

    private static func live(_ account: HikerRoutes) -> Parts? {
        guard HikerPhotos.isLive else { return nil }
        let folder = URL.applicationSupportDirectory.appending(path: "SentPhotos", directoryHint: .isDirectory)
        return parts(in: folder, box: WebSentPhotoBox(), finder: VisionFinder(), account)
    }

    static func parts(
        in folder: URL, box: any SentPhotoBox, finder: any PrivatePartsFinder, _ account: HikerRoutes
    ) -> Parts? {
        // Without the account nobody could take one back.
        guard let safe = account.safe else { return nil }
        let sent = SentPhotos(folder: folder)
        return Parts(sent: sent, sender: PhotoSender(sent: sent, box: box, safe: safe), finder: finder)
    }

    init(_ parts: Parts?, _ account: HikerRoutes, pause: Duration = .seconds(70)) {
        (self.parts, self.account, self.pause) = (parts, account, pause)
        guard let parts else { return }
        account.other = self
        parts.sent.tidy()
        look()
    }

    // MARK: How they stand

    /// Of a photo of a hike. One that is still being taken back can be there next to the new one.
    func entry(of photo: HikePhoto.ID) -> SentPhotos.Entry? {
        entries.last { $0.photo == photo && $0.state != .takingBack } ?? entries.last { $0.photo == photo }
    }

    func entries(of hike: HikeRecording.ID) -> [SentPhotos.Entry] { entries.filter { $0.hike == hike } }

    /// Deleting the account didn't finish, so nobody knows whether this one is still there.
    func isUnsure(_ entry: SentPhotos.Entry) -> Bool {
        if case .notTaken = entry.state { return false }
        return account.isLeaving
    }

    /// It was sent with another Apple Account than the one that the hiker is signed in with now. So nobody knows how it stands, and it can't
    /// be taken back with this one.
    func isOfAnother(_ entry: SentPhotos.Entry) -> Bool {
        if case .notTaken = entry.state { return false }
        return entry.isOfAnother(than: account.signedInAs)
    }

    /// For sending. Whose photo one is has to be known then, for taking it back.
    var isSignedIn: Bool { account.signedInAs != nil }

    /// Something waits until the hiker signs in again.
    var needsSignIn: Bool { !account.isSignedIn && (takesBackUnknown || entries.contains(where: \.isWaiting)) }
    /// Or until they sign in with the other account.
    var needsOtherAccount: Bool { entries.contains { $0.isWaiting && isOfAnother($0) } }
    /// Or for the service.
    var isWaiting: Bool { takesBackUnknown || entries.contains { $0.isWaiting && !isOfAnother($0) } }

    /// For the question before the hiker deletes what these were made of. Nil when others have none of them.
    func textBeforeDeleting(_ entries: [SentPhotos.Entry]) -> String? {
        SentPhotoWords.beforeDeleting(entries, ofAnother: entries.filter(isOfAnother), isLost: isLost)
    }

    /// A small picture of what was sent. There is none of one from another iPhone.
    func small(_ id: PhotoForOthers.ID) -> URL? { parts?.sent.small(id) }

    // MARK: What the hiker does

    /// What they are made ready with, before anything goes.
    func photosToSend(_ photos: [PhotosToSend.Chosen], of hike: HikeRecording.ID) -> PhotosToSend? {
        parts.map { PhotosToSend(photos, of: hike, finder: $0.finder) }
    }

    /// The hiker has said yes to all that is asked.
    func agree() throws {
        try parts?.sent.agree()
        look()
    }

    /// Goes on by itself, also when the app is closed meanwhile.
    func send(_ offers: [SentPhotos.Offer]) throws {
        guard let parts else { return }
        try parts.sent.send(offers)
        // Whoever sends one wants the account.
        try? account.goesOn()
        run()
    }

    func takeBack(_ id: PhotoForOthers.ID) throws {
        try parts?.sent.takeBack(id)
        run()
    }

    /// The hiker removes a photo from its hike. Call it first: without this written down, what others have would stay there.
    func forget(photo: HikePhoto.ID) throws {
        try parts?.sent.forget(photo: photo)
        run()
    }

    /// These hikes are about to be deleted. Call it first, as with one photo.
    func forget(hikes isToGo: (HikeRecording.ID) -> Bool) throws {
        try parts?.sent.forget(hikes: isToGo)
        run()
    }

    func deleting(
        _ account: String, _ delete: @escaping @Sendable () async throws -> Bool
    ) async throws -> Bool {
        guard let parts else { return try await delete() }
        defer { look() }
        return try await parts.sender.deleting(account, delete)
    }

    // MARK: Rounds

    func cameToFront() {
        let isOld = !(0..<86_400).contains(Date.now.timeIntervalSince(askedAt))
        if isOld, entries.contains(where: { $0.state == .waiting && !isOfAnother($0) }) { run(asksHowTheyStand: true) }
    }

    func run() { run(asksHowTheyStand: false) }

    /// Tries what waits. Without anything that waits, and without asking how they stand, it connects to nothing.
    func run(asksHowTheyStand: Bool) {
        guard let parts else { return }
        look()
        guard account.mayConnect() else { return tryLater() }
        next?.cancel()
        rounds += 1
        if asksHowTheyStand { askedAt = .now }
        let isFree: @Sendable () async -> Bool = { @MainActor [mayConnect = account.mayConnect] in mayConnect() }
        Task {
            problem = await parts.sender.run(asksHowTheyStand: asksHowTheyStand, mayConnect: isFree)
            rounds -= 1
            look()
            // The session can have ended.
            account.look()
            tryLater()
        }
    }

    private func tryLater() {
        next?.cancel()
        // Only the hiker can sign in again.
        guard isInFront, problem != .signIn, let parts, (try? parts.sent.isWaiting(as: account.safe?.session)) ?? true
        else { return }
        next = Task { [pause, account] in
            repeat {
                do { try await Task.sleep(for: pause) } catch { return }
            } while !account.mayConnect()
            if !Task.isCancelled { run() }
        }
    }

    /// A hike begins.
    func stop() { parts?.sender.stop() }

    /// When they can't be read now, they are as they were.
    private func look() {
        guard let parts else { return }
        entries = (try? parts.sent.entries) ?? entries
        isAgreed = (try? parts.sent.isAgreed) ?? isAgreed
        isLost = (try? parts.sent.isLost) ?? isLost
        takesBackUnknown = (try? parts.sent.takesBackUnknown) ?? takesBackUnknown
    }
}

#if DEBUG
    /// A folder in place of the service, `PHOTOS_TO`, for UI tests and pictures. With it, this is there although it is switched off. A
    /// file named `offline` means that there is no connection, `full` that the service takes nothing now, `out` that the session has
    /// ended, `ask` that it wants another yes, and `many` that there are too many. What arrives is in `<id>.json`, and `<id>.state`
    /// says what became of it, such as `refused person`. `PHOTOS_BLUR` says what is found in each photo, as `x,y,width,height;…`, as
    /// what Vision finds can change with each iOS.
    struct TestSentPhotoBox: SentPhotoBox {
        private let folder: URL
        private let given: Given?
        let pause: Duration

        /// Nil when the app wasn't started by a test, and for one that brings no photos while it is switched off. Once it is on, that one
        /// gets a service that isn't there.
        init?() {
            let all = ProcessInfo.processInfo.environment
            let none = HikerPhotos.isLive ? all["TRAILS_ROOT"].map { "\($0)/../NoPhotos" } : nil
            guard let path = all["PHOTOS_TO"] ?? none else { return nil }
            folder = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
            pause = .seconds(all["PHOTOS_PAUSE"].flatMap(Double.init) ?? 70)
            given = all["PHOTOS_BLUR"].map(Given.init)
        }

        @MainActor func parts(_ account: HikerRoutes) -> PhotoSending.Parts? {
            PhotoSending.parts(
                in: folder.deletingLastPathComponent().appending(path: "PhotosOnPhone", directoryHint: .isDirectory),
                box: self, finder: given ?? VisionFinder(), account)
        }

        private struct Given: PrivatePartsFinder {
            let boxes: [CGRect]

            init(_ text: String) {
                boxes = text.split(separator: ";").map { $0.split(separator: ",").compactMap { Double($0) } }
                    .filter { $0.count == 4 }.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
            }
            func parts(of image: CGImage) async -> [PhotoBlur]? { boxes.map { PhotoBlur($0, isFound: true) } }
        }

        private func url(_ name: String) -> URL { folder.appending(path: name) }
        private func isThere(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }

        private func connect(_ what: String) throws(SentPhotoProblem) {
            let asked = (try? String(contentsOf: url("asked.txt"), encoding: .utf8)) ?? ""
            try? Data("\(asked)\(what)\n".utf8).write(to: url("asked.txt"))
            if isThere("offline") { throw .noConnection }
            if isThere("full") { throw .notNow }
            if isThere("out") { throw .signIn }
        }

        private var gone: [String] {
            ((try? String(contentsOf: url("gone.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }

        func send(_ photo: PhotoForOthers, asked: Int, as session: String) async throws(SentPhotoProblem) {
            try connect("send")
            if isThere("ask") { throw .ask }
            if isThere("many") { throw .tooMany }
            if gone.contains(photo.id) { throw .refused }
            let all: [String: any Sendable] = [
                "format": 1, "id": photo.id, "trail": photo.trail, "at": [photo.at.latitude, photo.at.longitude],
                "month": photo.month, "asked": asked, "picture": photo.picture.base64EncodedString(),
            ]
            do {
                try Data(session.utf8).write(to: url("\(photo.id).of"))
                try JSONSerialization.data(withJSONObject: all).write(to: url("\(photo.id).json"))
            } catch { throw .notNow }
        }

        /// Of another account the service says nothing, and takes nothing back.
        private func isOf(_ session: String, _ id: PhotoForOthers.ID) -> Bool {
            guard let own = try? String(contentsOf: url("\(id).of"), encoding: .utf8) else { return true }
            return own == session
        }

        func takeBack(_ id: PhotoForOthers.ID, as session: String) async throws(SentPhotoProblem) {
            try connect("take-back")
            guard isOf(session, id) else { throw .refused }
            for kind in ["json", "state", "of"] { try? FileManager.default.removeItem(at: url("\(id).\(kind)")) }
            try? Data((gone + [id]).joined(separator: "\n").utf8).write(to: url("gone.txt"))
        }

        func standing(as session: String) async throws(SentPhotoProblem) -> PhotoStanding {
            try connect("standing")
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let ids = files.filter { $0.wholeMatch(of: /[0-9a-f]{32}\.json/) != nil }.sorted().map {
                String($0.dropLast(5))
            }
            .filter { isOf(session, $0) }
            let photos = ids.map { id in
                let words = (try? String(contentsOf: url("\(id).state"), encoding: .utf8))?
                    .split(whereSeparator: \.isWhitespace).map(String.init)
                var now = ["id": id, "state": words?.first ?? "waiting"]
                now["reason"] = words?.dropFirst().first
                return now
            }
            do {
                return try JSONDecoder().decode(
                    PhotoStanding.self, from: JSONSerialization.data(withJSONObject: ["photos": photos]))
            } catch { throw .notNow }
        }
    }
#endif
