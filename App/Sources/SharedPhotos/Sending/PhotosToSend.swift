import CoreGraphics
import Foundation
import Observation
import TrailKit

/// The photos that the hiker has picked to send, while they look at each. What they see of one is exactly what goes: the same bytes, the
/// same place and the same month.
@MainActor @Observable
final class PhotosToSend {
    /// One that can be sent.
    struct Chosen {
        var photo: HikePhoto
        /// The hiker's own copy.
        var file: URL
        var places: PhotoPlaces
        var month: String
    }

    struct Draft: Identifiable {
        let chosen: Chosen
        var id: HikePhoto.ID { chosen.photo.id }
        /// Which of its places. At first where it was taken.
        var at: Int
        /// Nil until the app has looked for faces and number plates.
        fileprivate(set) var blurs: [PhotoBlur]?
        /// False when it couldn't look for them.
        fileprivate(set) var wasLookedAt = true
        fileprivate(set) var ready: ReadyPhoto?
        /// Those that are in `ready`.
        fileprivate var drawn: [PhotoBlur]?
        fileprivate(set) var problem: ReadyPhoto.Problem?

        var place: PhotoPlace { chosen.places.all[at] }
        /// The picture has all of its blurs, and no others.
        var isReady: Bool { ready != nil && blurs != nil && drawn == blurs }
        /// The last one that was on the screen.
        fileprivate var seen: Data?
        /// Those very bytes were on the screen. Nothing goes before that.
        var isSeen: Bool { isReady && seen == ready?.picture }
    }

    let hike: HikeRecording.ID
    private(set) var drafts: [Draft]
    private let finder: any PrivatePartsFinder

    init(_ photos: [Chosen], of hike: HikeRecording.ID, finder: any PrivatePartsFinder) {
        (self.hike, self.finder) = (hike, finder)
        drafts = photos.map { Draft(chosen: $0, at: $0.places.first) }
    }

    subscript(_ id: HikePhoto.ID) -> Draft? { drafts.first { $0.id == id } }

    private func change(_ id: HikePhoto.ID, _ change: (inout Draft) -> Void) {
        if let index = drafts.firstIndex(where: { $0.id == id }) { change(&drafts[index]) }
    }

    /// Looks for what has to be blurred, and draws it anew. The second time it does nothing.
    func prepare(_ id: HikePhoto.ID) async {
        guard let draft = self[id], draft.blurs == nil, draft.problem == nil else { return }
        let found = await Self.look(at: draft.chosen.file, with: finder)
        if Task.isCancelled { return }
        change(id) {
            // Two can look at the same time, and the hiker can have begun after the first.
            guard $0.blurs == nil else { return }
            ($0.blurs, $0.wasLookedAt) = (found ?? [], found != nil)
        }
        await draw(id)
    }

    @concurrent
    private static func look(at file: URL, with finder: any PrivatePartsFinder) async -> [PhotoBlur]? {
        guard let image = PhotoCopy.image(at: file, longest: PhotoCopy.longest) else { return nil }
        return await finder.parts(of: image)
    }

    /// Until it is drawn with these it can't be sent.
    func set(_ blurs: [PhotoBlur], of id: HikePhoto.ID) {
        change(id) { $0.blurs = blurs }
        Task { await draw(id) }
    }

    private func draw(_ id: HikePhoto.ID) async {
        guard let draft = self[id], let blurs = draft.blurs, !draft.isReady else { return }
        let drawn = await Self.draw(draft.chosen.file, blurs)
        change(id) {
            // The hiker can have changed them meanwhile, and then that comes next.
            guard $0.blurs == blurs else { return }
            switch drawn {
            case .success(let ready): ($0.ready, $0.drawn) = (ready, blurs)
            case .failure(let problem): ($0.problem, $0.ready) = (problem, nil)
            }
        }
    }

    @concurrent
    private static func draw(_ file: URL, _ blurs: [PhotoBlur]) async -> Result<ReadyPhoto, ReadyPhoto.Problem> {
        do { return .success(try ReadyPhoto(of: file, blurs: blurs)) } catch {
            return .failure(error as? ReadyPhoto.Problem ?? .isNoPicture)
        }
    }

    /// That picture is on the screen.
    func saw(_ picture: Data, of id: HikePhoto.ID) { change(id) { $0.seen = picture } }

    /// Along the trail.
    func move(_ id: HikePhoto.ID, to place: Int) {
        change(id) { if $0.chosen.places.all.indices.contains(place) { $0.at = place } }
    }

    func leaveOut(_ id: HikePhoto.ID) { drafts.removeAll { $0.id == id } }

    /// All of them as the hiker has seen them. Nil as long as one isn't ready, or they haven't.
    var offers: [SentPhotos.Offer]? {
        guard !drafts.isEmpty, drafts.allSatisfy(\.isSeen) else { return nil }
        return drafts.compactMap { draft in
            draft.ready.map {
                SentPhotos.Offer(
                    PhotoForOthers(
                        trail: draft.place.trail, at: draft.place.at, month: draft.chosen.month, picture: $0.picture),
                    small: $0.small, of: draft.id, hike: hike)
            }
        }
    }

    // MARK: Which can go

    /// Why a photo can't be sent.
    enum Trouble: Error, Hashable {
        case place(PhotoPlaces.Problem)
        /// Its time can't be right.
        case month
    }

    /// Of each photo of a hike, where it can be shown, or why it can't be.
    static func find(
        _ photos: [HikePhoto], of recording: HikeRecording, in store: HikeStore, on edition: Edition
    ) async -> [HikePhoto.ID: Result<Chosen, Trouble>] {
        let places = await edition.places(
            for: photos, on: await times(of: recording.id, in: store), of: recording.hikeID)
        return Dictionary(
            uniqueKeysWithValues: photos.map { photo in
                let file = store.picture(of: photo.id, in: recording.id)
                return (
                    photo.id,
                    (places[photo.id] ?? .failure(.notKnown)).mapError(Trouble.place).flatMap { places in
                        // When the photo doesn't say, it was on that hike all the same.
                        guard let month = PhotoMonth.of(photo.takenAt ?? recording.startedAt) else {
                            return .failure(.month)
                        }
                        return .success(Chosen(photo: photo, file: file, places: places, month: month))
                    }
                )
            })
    }

    @concurrent
    private static func times(of hike: HikeRecording.ID, in store: HikeStore) async -> WalkedTimes? {
        store.times(of: hike)?.times
    }
}

/// So that a page can be about them.
extension PhotosToSend: Hashable {
    nonisolated static func == (one: PhotosToSend, other: PhotosToSend) -> Bool { one === other }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
