import Foundation
import Observation
import TrailKit

/// Photos that other hikers took on the trails. They come ahead of time, for whole regions, and never because somebody looks at one.
/// Nothing connects during a hike. share/README.md has the contract.
@MainActor @Observable
final class TrailPhotos {
    /// Everything it works with. Nil while it is switched off, and then it reads, writes and asks for nothing at all.
    struct Parts {
        var shelf: PhotoShelf
        var getter: PhotoGetter

        init(shelf: PhotoShelf, box: any PhotoListBox) {
            (self.shelf, getter) = (shelf, PhotoGetter(shelf: shelf, box: box))
        }
    }

    /// "Photos from hikers".
    nonisolated static let areWanted = Setting<Bool>("trailPhotos") { true }

    /// What decides about them, as it is now.
    struct Moment: Equatable {
        var areWanted: Bool
        /// Those whose maps are on this iPhone.
        var regions: Set<Region.ID>
        var edition: Int
        var connection: Connection.Kind
        var isOnAHike: Bool

        /// Other photos belong on this iPhone.
        func wantsOthers(than other: Moment) -> Bool {
            (areWanted, regions, edition) != (other.areWanted, other.regions, other.edition)
        }
    }

    /// Only those whose pictures are on this iPhone, in the order of the list.
    private(set) var photos: [Hike.ID: [ListedPhoto]] = [:] { didSet { change += 1 } }
    /// Another number each time they are others.
    private(set) var change = 0
    /// What all of it takes.
    private(set) var bytes = 0
    /// Reported or hidden while the app runs. A round that is under way can still bring them.
    @ObservationIgnored private var gone: Set<ListedPhoto.ID> = []
    /// Only then it asks for anything.
    @ObservationIgnored var isInFront = false { didSet { if !isInFront { next?.cancel() } } }
    /// Nil until the trails and the maps are read.
    @ObservationIgnored private var moment: Moment?
    @ObservationIgnored private var region: @Sendable (Hike.ID) -> Region.ID? = { _ in nil }
    /// `follow` has it, which the tests of this file don't need.
    @ObservationIgnored var following: Task<Void, Never>?
    /// The next try, while a report waits.
    @ObservationIgnored private var next: Task<Void, Never>?
    private let pause: Duration
    private let parts: Parts?
    var isOffered: Bool { parts != nil }

    convenience init() {
        #if DEBUG
            let test = TestPhotoBox()
            // A test that brings none along, once this is live: a service that isn't there, so that it never needs a connection.
            let none = TestPhotoBox.none.map { HikerPhotos.isLive ? $0.parts : nil }
            self.init(test.map(\.parts) ?? none ?? Self.live, pause: test?.pause ?? .seconds(70))
        #else
            self.init(Self.live)
        #endif
    }

    private static var live: Parts? {
        guard HikerPhotos.isLive else { return nil }
        let folder = URL.applicationSupportDirectory.appending(path: "TrailPhotos", directoryHint: .isDirectory)
        return Parts(shelf: PhotoShelf(folder: folder), box: WebPhotoListBox())
    }

    init(_ parts: Parts?, pause: Duration = .seconds(70)) { (self.parts, self.pause) = (parts, pause) }

    // MARK: For the screens

    func file(of photo: ListedPhoto) -> URL? { parts?.shelf.file(of: photo) }

    /// Those on a trail, in the order along it. The trail is gone through for that, so off the main thread.
    func placed(on hike: Hike) async -> [PlacedPhoto] {
        guard let photos = photos[hike.id] else { return [] }
        return await Self.place(photos, on: hike)
    }

    @concurrent
    private static func place(_ photos: [ListedPhoto], on hike: Hike) async -> [PlacedPhoto] { hike.placed(photos) }

    /// It is gone from this iPhone at once and for good, and nobody is told.
    func hide(_ id: ListedPhoto.ID) throws {
        guard let parts else { return }
        try parts.shelf.hide(id)
        leaveOut(id)
    }

    /// The same, and the service is told as soon as there is a connection.
    func report(_ id: ListedPhoto.ID, for reason: PhotoReport) throws {
        guard let parts else { return }
        try parts.shelf.report(id, for: reason.rawValue)
        leaveOut(id)
        run()
    }

    private func leaveOut(_ id: ListedPhoto.ID) {
        gone.insert(id)
        for (trail, all) in photos where all.contains(where: { $0.id == id }) {
            photos[trail] = all.filter { $0.id != id }
        }
    }

    // MARK: Rounds

    func take(_ new: Moment, region: @escaping @Sendable (Hike.ID) -> Region.ID?) {
        guard new != moment else { return }
        let old = moment
        (moment, self.region) = (new, region)
        let isOther = old.map(new.wantsOthers) ?? true
        if new.isOnAHike || isOther { parts?.getter.stop() }
        // During a hike only what has to go goes.
        if isOther || !new.isOnAHike { run() }
    }

    /// With the other files for the trails, at most once a day.
    func cameToFront() { run() }

    private func run() {
        guard let parts, let moment else { return }
        next?.cancel()
        let wish = moment.areWanted ? PhotoGetter.Wish(regions: moment.regions, region: region) : nil
        Task(priority: .utility) { [weak self] in
            let problem = await parts.getter.run(wish) { [weak self] in
                await self?.way ?? .none
            } here: { [weak self] photos, bytes in
                let sorted = Dictionary(grouping: photos, by: \.trail)
                await self?.show(sorted, bytes)
            }
            if problem != nil { self?.tryLater() }
        }
    }

    private var way: PhotoGetter.Way {
        guard isInFront, let moment, !moment.isOnAHike else { return .none }
        return switch moment.connection {
        case .wifi: .wifi
        case .cellular: .anything
        case .none: .none
        }
    }

    private func show(_ new: [Hike.ID: [ListedPhoto]], _ bytes: Int) {
        let new = gone.isEmpty ? new : new.mapValues { $0.filter { !gone.contains($0.id) } }
        if new != photos { photos = new }
        if bytes != self.bytes { self.bytes = bytes }
    }

    /// A report still waits, and iOS says that there is a connection.
    private func tryLater() {
        next?.cancel()
        guard isInFront else { return }
        next = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            // The app can have been left right after the time was up.
            if !Task.isCancelled { self?.run() }
        }
    }
}

#if DEBUG
    /// A folder in place of the service, for UI tests and pictures. In it `list.json` is the list, and `<id>.jpg` a picture. A file named
    /// `offline` means that there is no connection, and `full` that the service can't do anything now.
    struct TestPhotoBox: PhotoListBox {
        private let folder: URL
        private let most: Int
        /// Between two tries.
        let pause: Duration

        /// Nil when a test brings no photos along.
        init?() {
            guard let path = ProcessInfo.processInfo.environment["PHOTOS_TO"] else { return nil }
            self.init(path)
        }

        private init(_ path: String) {
            let given = ProcessInfo.processInfo.environment
            folder = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
            // To measure with more than there ever are.
            most = given["PHOTOS_MOST"].flatMap(Int.init) ?? PhotoShelf.most
            pause = .seconds(given["PHOTOS_PAUSE"].flatMap(Double.init) ?? 70)
        }

        /// Nil when the app wasn't started by a test.
        static var none: TestPhotoBox? {
            ProcessInfo.processInfo.environment["TRAILS_ROOT"].map { TestPhotoBox("\($0)/../NoPhotos") }
        }

        @MainActor var parts: TrailPhotos.Parts {
            let phone = folder.deletingLastPathComponent().appending(
                path: "TrailPhotosOnPhone", directoryHint: .isDirectory)
            return TrailPhotos.Parts(shelf: PhotoShelf(folder: phone, most: most), box: self)
        }

        private func url(_ name: String) -> URL { folder.appending(path: name) }

        /// Notes what was asked for, so that a test sees that nothing was.
        private func ask(_ what: String) throws(RouteBoxProblem) {
            let asked = (try? String(contentsOf: url("asked.txt"), encoding: .utf8)) ?? ""
            try? Data("\(asked)\(what)\n".utf8).write(to: url("asked.txt"))
            func isThere(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }
            if isThere("offline") { throw .noConnection }
            if isThere("full") { throw .notNow }
        }

        func list() async throws(RouteBoxProblem) -> Data {
            try ask("list")
            guard let list = try? Data(contentsOf: url("list.json")) else { throw .notNow }
            return list
        }

        func picture(of photo: ListedPhoto) async throws(RouteBoxProblem) -> Data {
            try ask("picture \(photo.id)")
            guard let picture = try? Data(contentsOf: url("\(photo.id).jpg")) else { throw .refused }
            return picture
        }

        func report(_ id: ListedPhoto.ID, for reason: String) async throws(RouteBoxProblem) {
            try ask("report \(id) \(reason)")
        }
    }
#endif
