import Foundation
import Observation
import TrailKit

/// Where a photo comes from that the hiker has picked.
protocol PhotoSource: Sendable {
    /// A file of its own in `HikePhotos.folder`, which is deleted once the app has its copy. Throws when the photo can't be had now,
    /// such as one that is only in iCloud.
    func file() async throws -> URL
}

/// The hiker's own photos of finished hikes. They stay on this iPhone.
@MainActor @Observable
final class HikePhotos {
    /// Photos on their way in.
    struct Adding: Equatable {
        let hike: HikeRecording.ID
        /// The one it is at, from 1.
        var number = 1
        let count: Int
    }

    /// What came of the last ones that were added to a hike.
    struct Outcome: Equatable {
        var added = 0
        var wereThere = 0
        /// Couldn't be had now.
        var notLoaded = 0
        var noPicture = 0
        /// Didn't get in as the iPhone is full, or as it couldn't be saved for another reason.
        var notSaved = 0
        var isNoRoom = false
    }

    /// Originals on their way, on the same disk, so that a copy takes no room.
    nonisolated static let folder = URL.temporaryDirectory.appending(
        path: "PhotosOnTheWay", directoryHint: .isDirectory)

    private(set) var adding: Adding?
    private(set) var outcomes: [HikeRecording.ID: Outcome] = [:]
    /// Of all hikes, and how much room they take, bytes. Nil until they were counted.
    private(set) var total: (count: Int, bytes: Int)?
    /// Of the hikes that were looked at.
    private var photos: [HikeRecording.ID: [HikePhoto]] = [:]
    @ObservationIgnored private var work: Task<Void, Never>?
    private let store: HikeStore

    init(_ store: HikeStore) { self.store = store }

    /// In the order of the walk, and those without a place last. Nil until they are read.
    func of(_ hike: HikeRecording.ID) -> [HikePhoto]? { photos[hike] }

    func picture(of photo: HikePhoto.ID, in hike: HikeRecording.ID) -> URL { store.picture(of: photo, in: hike) }

    func read(_ hike: HikeRecording.ID) async {
        let found = await Self.find(hike, in: store)
        // Once some are added or removed, those are known.
        if photos[hike] == nil { photos[hike] = found }
    }

    @concurrent
    private static func find(_ hike: HikeRecording.ID, in store: HikeStore) async -> [HikePhoto] {
        store.photos(of: hike)
    }

    /// Call it when the page that shows the total is open.
    func count() async { total = await Self.count(in: store) }

    @concurrent
    private static func count(in store: HikeStore) async -> (count: Int, bytes: Int) { store.allPhotos() }

    /// What the app left behind when it was closed while it added or removed some. At the start.
    func tidy() async {
        guard adding == nil else { return }
        await Self.tidy(store)
    }

    @concurrent
    private static func tidy(_ store: HikeStore) async {
        // Not those of a round that has just begun.
        let old = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in old where !isOfThisStart(file) { try? FileManager.default.removeItem(at: file) }
        store.tidyPhotos()
    }

    // MARK: Adding

    private nonisolated static let thisStart = UUID().uuidString
    private nonisolated static func isOfThisStart(_ file: URL) -> Bool {
        file.lastPathComponent.hasPrefix(thisStart)
    }

    /// A name for an original that is on its way.
    nonisolated static func newFile(_ type: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(thisStart)-\(UUID().uuidString)").appendingPathExtension(type)
    }

    /// One after the other, so that no two large ones are in memory. It goes on when the page is left.
    func add(_ sources: [any PhotoSource], to recording: HikeRecording) {
        guard adding == nil, !sources.isEmpty else { return }
        let hike = recording.id
        (adding, outcomes[hike]) = (Adding(hike: hike, count: sources.count), nil)
        work = Task {
            var outcome = Outcome()
            let times = await Self.times(of: recording, in: store)
            for (index, source) in sources.enumerated() {
                if Task.isCancelled { return }
                adding?.number = index + 1
                let came = await Self.take(source, to: hike, times, in: store)
                // What came in after all shows, also after "Stop".
                if case .added(let photo) = came { insert(photo, in: hike) }
                if Task.isCancelled { return }
                switch came {
                case .added: outcome.added += 1
                case .wasThere: outcome.wereThere += 1
                case .notLoaded: outcome.notLoaded += 1
                case .noPicture: outcome.noPicture += 1
                case .noRoom:
                    // The others have no room either.
                    (outcome.notSaved, outcome.isNoRoom) = (outcome.notSaved + sources.count - index, true)
                    return finish(hike, outcome)
                case .notSaved: outcome.notSaved += 1
                case .hikeIsGone: return finish(hike, nil)
                }
            }
            finish(hike, outcome)
        }
    }

    private func finish(_ hike: HikeRecording.ID, _ outcome: Outcome?) { (adding, outcomes[hike]) = (nil, outcome) }

    private func insert(_ photo: HikePhoto, in hike: HikeRecording.ID) {
        photos[hike] = ((photos[hike] ?? []) + [photo]).inOrder
    }

    /// Those that are in stay.
    func stop() {
        work?.cancel()
        (work, adding) = (nil, nil)
    }

    private enum Came {
        case added(HikePhoto), wasThere, notLoaded, noPicture, noRoom, notSaved, hikeIsGone
    }

    /// Follows the whole recording again, so off the main thread. Without it the photos have no place.
    @concurrent
    private static func times(of recording: HikeRecording, in store: HikeStore) async -> WalkedTimes? {
        try? store.times(of: recording)
    }

    @concurrent
    private static func take(
        _ source: any PhotoSource, to hike: HikeRecording.ID, _ times: WalkedTimes?, in store: HikeStore
    ) async -> Came {
        let original: URL
        do { original = try await source.file() } catch { return error.isNoRoom ? .noRoom : .notLoaded }
        defer { try? FileManager.default.removeItem(at: original) }
        guard !Task.isCancelled else { return .notLoaded }
        guard let copy = try? PhotoCopy(of: original) else { return .noPicture }
        guard !Task.isCancelled else { return .notLoaded }
        let photo = HikePhoto(
            takenAt: copy.facts.takenAt, spot: times?.spot(of: copy.facts), addedAt: Date.now.timeIntervalSince1970)
        do {
            return switch try store.add(photo, picture: copy.picture, to: hike) {
            case .added(let photo): .added(photo)
            case .wasThere: .wasThere
            case .hikeIsGone: .hikeIsGone
            }
        } catch {
            return error.isNoRoom ? .noRoom : .notSaved
        }
    }

    // MARK: Removing

    func remove(_ photo: HikePhoto.ID, of hike: HikeRecording.ID) throws {
        try store.remove(photo, of: hike)
        photos[hike]?.removeAll { $0.id == photo }
        outcomes[hike] = nil
    }

    /// The hike is deleted, and its photos with it.
    func forget(_ hike: HikeRecording.ID) {
        if adding?.hike == hike { stop() }
        (photos[hike], outcomes[hike]) = (nil, nil)
    }

    /// The hiker has left the page, and has read what came of it.
    func forgetOutcome(of hike: HikeRecording.ID) { outcomes[hike] = nil }
}
