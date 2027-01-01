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
    /// Goes up with each change, so that nothing is taken for true that was read from the disk before it.
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var counting: Task<Void, Never>?
    private let store: HikeStore

    init(_ store: HikeStore) { self.store = store }

    /// In the order of the walk, and those without a place last. Nil until they are read.
    func of(_ hike: HikeRecording.ID) -> [HikePhoto]? { photos[hike] }

    func picture(of photo: HikePhoto.ID, in hike: HikeRecording.ID) -> URL { store.picture(of: photo, in: hike) }

    func read(_ hike: HikeRecording.ID) async {
        if photos[hike] == nil { photos[hike] = await upToDate { await Self.find(hike, in: $0) } }
    }

    /// Reads again when something has changed meanwhile.
    private func upToDate<Value: Sendable>(_ read: (HikeStore) async -> Value) async -> Value {
        while true {
            let before = changes
            let value = await read(store)
            if before == changes { return value }
        }
    }

    private func haveChanged() {
        changes += 1
        // Only once somebody wanted to know how many there are.
        guard total != nil, counting == nil else { return }
        counting = Task {
            await count()
            counting = nil
        }
    }

    @concurrent
    private static func find(_ hike: HikeRecording.ID, in store: HikeStore) async -> [HikePhoto] {
        store.photos(of: hike)
    }

    /// Call it when the page that shows the total is open, and before a question that says it. From then on it stays right by itself.
    func count() async { total = await upToDate { await Self.count(in: $0) } }

    @concurrent
    private static func count(in store: HikeStore) async -> (count: Int, bytes: Int) { store.allPhotos() }

    /// The hike has another recording now, such as a longer one from the watch, or couldn't be deleted as a whole.
    func recordingHasChanged(_ hike: HikeRecording.ID) async {
        await Self.place(hike, in: store)
        haveChanged()
        guard photos[hike] != nil else { return }
        let found = await upToDate { await Self.find(hike, in: $0) }
        if photos[hike] != nil { photos[hike] = found }
    }

    @concurrent
    private static func place(_ hike: HikeRecording.ID, in store: HikeStore) async {
        // Where they were is still better than nothing.
        try? store.placePhotos(of: hike)
    }

    /// What the app left behind when it was closed while it added or removed some, or replaced a hike. At the start.
    func tidy() async {
        await Self.tidyReplacements(store)
        guard adding == nil else { return }
        await Self.tidy(store)
    }

    @concurrent
    private static func tidyReplacements(_ store: HikeStore) async { store.tidyReplacements() }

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
            var times: RecordedTimes?
            for (index, source) in sources.enumerated() {
                if Task.isCancelled { return }
                adding?.number = index + 1
                let came: Came
                (came, times) = await Self.take(source, to: hike, times, in: store)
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
        // It can have been read from the disk already, and then from another recording of the hike.
        if photos[hike]?.contains(where: { $0.id == photo.id }) != true {
            photos[hike] = ((photos[hike] ?? []) + [photo]).inOrder
        }
        haveChanged()
    }

    /// Those that are in stay.
    func stop() {
        work?.cancel()
        (work, adding) = (nil, nil)
    }

    private enum Came {
        case added(HikePhoto), wasThere, notLoaded, noPicture, noRoom, notSaved, hikeIsGone
    }

    /// - Parameter times: From the last one, as each of them needs all of the recording followed again.
    /// - Returns: Those for the next one. Another recording of the hike can have come from the watch.
    @concurrent
    private static func take(
        _ source: any PhotoSource, to hike: HikeRecording.ID, _ times: RecordedTimes?, in store: HikeStore
    ) async -> (Came, RecordedTimes?) {
        var times = times
        let came = await take(source, to: hike, &times, in: store)
        return (came, times)
    }

    private nonisolated static func take(
        _ source: any PhotoSource, to hike: HikeRecording.ID, _ times: inout RecordedTimes?, in store: HikeStore
    ) async -> Came {
        let original: URL
        do { original = try await source.file() } catch { return error.isNoRoom ? .noRoom : .notLoaded }
        defer { try? FileManager.default.removeItem(at: original) }
        guard !Task.isCancelled else { return .notLoaded }
        guard let copy = try? PhotoCopy(of: original) else { return .noPicture }
        guard !Task.isCancelled else { return .notLoaded }
        do {
            while true {
                guard let now = times ?? store.times(of: hike) else { return .hikeIsGone }
                times = now
                let photo = HikePhoto(
                    takenAt: copy.facts.takenAt, spot: now.times?.spot(of: copy.facts),
                    addedAt: Date.now.timeIntervalSince1970)
                switch try store.add(photo, picture: copy.picture, to: hike, on: now.version) {
                case .added(let photo): return .added(photo)
                case .wasThere: return .wasThere
                case .hikeIsGone: return .hikeIsGone
                case .hikeIsAnother: times = nil
                }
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
        haveChanged()
    }

    /// The hike is deleted, and its photos with it.
    func forget(_ hike: HikeRecording.ID) {
        if adding?.hike == hike { stop() }
        (photos[hike], outcomes[hike]) = (nil, nil)
        haveChanged()
    }

    /// The hiker has left the page, and has read what came of it.
    func forgetOutcome(of hike: HikeRecording.ID) { outcomes[hike] = nil }
}
