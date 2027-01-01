import Foundation
import WaterKit

/// A photo that the hiker has added to a finished hike. The picture is a file of its own, and has nothing in it but the picture.
public struct HikePhoto: Sendable, Hashable, Identifiable, Codable {
    public let id: UUID
    /// Unix seconds. Nil when the photo didn't say, or when its own location said that it is wrong.
    public var takenAt: Double?
    /// Where on the hike it was taken. Nil when nobody knows.
    public var spot: PhotoSpot?
    public var addedAt: Double

    public init(id: UUID = UUID(), takenAt: Double?, spot: PhotoSpot?, addedAt: Double) {
        (self.id, self.takenAt, self.spot, self.addedAt) = (id, takenAt, spot, addedAt)
    }

    /// - Parameter times: Nil when the recording can't be read. Then it has no place.
    public init(_ facts: PhotoFacts, on times: WalkedTimes?, addedAt: Double) {
        // Its own location isn't kept. A time that is wrong would be believed on another recording, so it isn't either.
        self.init(
            takenAt: (times?.trusted(facts) ?? facts).takenAt, spot: times?.spot(of: facts), addedAt: addedAt)
    }

    /// Gives it its place on another recording of its hike.
    mutating func place(on times: WalkedTimes) {
        if let spot, !spot.isByTime {
            // The place it got by its own location is what is left of that.
            let facts = times.trusted(PhotoFacts(takenAt: takenAt, place: spot.place))
            (takenAt, self.spot) = (facts.takenAt, times.spot(of: facts))
        } else {
            // Where the old recording had the hiker at that time is no location of the photo.
            spot = takenAt.flatMap(times.spot(at:))
        }
    }

    fileprivate static func isBefore(_ one: HikePhoto, _ other: HikePhoto) -> Bool {
        func key(_ photo: HikePhoto) -> (Double, Double, Double) {
            (photo.spot?.along ?? .infinity, photo.takenAt ?? .infinity, photo.addedAt)
        }
        return key(one) < key(other)
    }
}

extension [HikePhoto] {
    /// In the order of the walk, and those without a place last.
    public var inOrder: [HikePhoto] { sorted(by: HikePhoto.isBefore) }
}

/// A place on the line of a hike.
public struct PhotoSpot: Sendable, Hashable, Codable {
    public var place: Coordinate
    /// m from where the hike began.
    public var along: Double
    /// False when the hiker came by here again and nobody knows which time it was. Then `along` is the first.
    public var isOnce: Bool
    /// Found by the time of the photo, and not by what it said of its own place.
    public var isByTime: Bool

    public init(place: Coordinate, along: Double, isOnce: Bool = true, isByTime: Bool = false) {
        (self.place, self.along, self.isOnce, self.isByTime) = (place, along, isOnce, isByTime)
    }

    /// A photo that can't be read is one that nobody sees. So what was added later may be missing.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        place = try values.decode(Coordinate.self, forKey: .place)
        along = try values.decode(Double.self, forKey: .along)
        isOnce = try values.decode(Bool.self, forKey: .isOnce)
        isByTime = try values.decodeIfPresent(Bool.self, forKey: .isByTime) ?? false
    }
}

/// Photos that are too close together to be seen next to each other.
public struct PhotoGroup: Sendable, Equatable {
    /// In the order of the walk. The group is where its first one is.
    public var photos: [HikePhoto.ID]
    public var place: Coordinate

    /// - Parameters:
    ///   - photos: In the order of the walk. Those without a place are left out.
    ///   - distance: How far apart two groups are at least, m.
    public static func all(_ photos: [HikePhoto], apart distance: Double) -> [PhotoGroup] {
        var groups: [PhotoGroup] = []
        for photo in photos {
            guard let place = photo.spot?.place else { continue }
            if let index = groups.firstIndex(where: { $0.place.isNear(place, within: distance) }) {
                groups[index].photos.append(photo.id)
            } else {
                groups.append(PhotoGroup(photos: [photo.id], place: place))
            }
        }
        return groups
    }
}

/// The photos of a hike are in its folder. Each has one of its own, which gets its name last: so a photo is there with all that belongs
/// to it, or not at all.
extension HikeStore {
    private static let photosFolder = "Photos"
    private static let pictureFile = "photo.jpg"
    private static let aboutFile = "about.json"

    private func photos(_ hike: HikeRecording.ID) -> URL {
        root.appending(path: hike.uuidString, directoryHint: .isDirectory)
            .appending(path: Self.photosFolder, directoryHint: .isDirectory)
    }

    private func folder(of photo: HikePhoto.ID, _ hike: HikeRecording.ID) -> URL {
        photos(hike).appending(path: photo.uuidString, directoryHint: .isDirectory)
    }

    public func picture(of photo: HikePhoto.ID, in hike: HikeRecording.ID) -> URL {
        folder(of: photo, hike).appending(path: Self.pictureFile)
    }

    /// In the order of the walk, and those without a place last.
    public func photos(of hike: HikeRecording.ID) -> [HikePhoto] {
        disk.contents(of: photos(hike)).compactMap { folder in
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                let about = try? Data(contentsOf: folder.appending(path: Self.aboutFile))
            else { return nil }
            return try? JSONDecoder().decode(HikePhoto.self, from: about)
        }.inOrder
    }

    public func hasPhotos(_ hike: HikeRecording.ID) -> Bool { !disk.contents(of: photos(hike)).isEmpty }

    public enum AddedPhoto: Sendable, Equatable {
        case added(HikePhoto)
        /// The same picture is there already.
        case wasThere
        /// The hike was deleted meanwhile, and a photo doesn't bring it back.
        case hikeIsGone
        /// Another recording of it has come meanwhile, so the photo needs its place on that one.
        case hikeIsAnother
    }

    /// - Parameters:
    ///   - picture: A JPEG with nothing else in it, as `PhotoCopy` makes them.
    ///   - version: The recording on which the photo has its place, from `times(of:)`.
    public func add(
        _ photo: HikePhoto, picture: Data, to hike: HikeRecording.ID, on version: Version
    ) throws -> AddedPhoto {
        try Self.changes.withLock { _ in
            guard let recording = saved(hike) else { return .hikeIsGone }
            // One that goes on again is another all the time. Its photos are placed once it is over.
            guard recording.endedAt == nil || self.version(of: recording) == version else { return .hikeIsAnother }
            for other in photos(of: hike) {
                let file = self.picture(of: other.id, in: hike)
                if disk.size(of: file) == picture.count, try Data(contentsOf: file) == picture { return .wasThere }
            }
            let folder = folder(of: photo.id, hike)
            let next = folder.appendingPathExtension("new")
            do {
                try disk.makeFolder(photos(hike))
                try disk.makeFolder(next)
                try disk.write(picture, to: next.appending(path: Self.pictureFile))
                try disk.write(JSONEncoder().encode(photo), to: next.appending(path: Self.aboutFile))
                try disk.rename(next, to: folder)
            } catch {
                try? disk.remove(next)
                throw error
            }
            return .added(photo)
        }
    }

    public func remove(_ photo: HikePhoto.ID, of hike: HikeRecording.ID) throws {
        try Self.changes.withLock { _ in
            let folder = folder(of: photo, hike)
            try removeNext(of: hike)
            // First what makes it a photo. A full disk allows no renaming, but this.
            try disk.remove(folder.appending(path: Self.aboutFile))
            try disk.remove(folder)
        }
    }

    /// Before the hike itself: cut off in the middle, the hike is still there to be deleted, and no photo is left that nobody sees.
    /// Only while `changes` is locked.
    func removeAll(photosOf hike: HikeRecording.ID) throws { try disk.remove(photos(hike)) }

    // MARK: On another recording

    /// Where the hiker was on the recording that is to take the place of another.
    struct NewTimes: Sendable {
        let recording: HikeRecording
        let lines: [RawFormat.GPSLine]
        let times: WalkedTimes
    }

    private struct NeedsTimes: Error {
        let recording: HikeRecording
        let lines: [RawFormat.GPSLine]
    }

    /// Changes something with `changes` locked that can put another recording in the place of a hike. Following a whole day again takes
    /// a moment, and the main thread may wait for `changes`. So that is done in between, and then the change begins anew: the hike
    /// can be another one by then.
    func replacing<Value: Sendable>(_ change: (NewTimes?) throws -> Value) throws -> Value {
        var times: NewTimes?
        while true {
            do {
                return try Self.changes.withLock { _ in try change(times) }
            } catch let needs as NeedsTimes {
                times = NewTimes(
                    recording: needs.recording, lines: needs.lines,
                    times: Self.times(of: needs.recording, needs.lines.map(\.fix)))
            }
        }
    }

    /// Nil for a hike without photos. Throws what makes `replacing` get them when these are none or of another recording, so before
    /// anything is changed.
    func check(
        _ times: NewTimes?, for recording: HikeRecording, _ lines: [RawFormat.GPSLine]
    ) throws -> WalkedTimes? {
        guard try disk.list(photos(recording.id))?.isEmpty == false else { return nil }
        guard let times, times.recording == recording, times.lines == lines else {
            throw NeedsTimes(recording: recording, lines: lines)
        }
        return times.times
    }

    /// - Parameter folder: That of the hike, or what is to take its place.
    func placePhotos(in folder: URL, on times: WalkedTimes) throws {
        let all = folder.appending(path: Self.photosFolder, directoryHint: .isDirectory)
        for folder in try disk.list(all) ?? [] where UUID(uuidString: folder.lastPathComponent) != nil {
            let file = folder.appending(path: Self.aboutFile)
            // One that was being removed has none.
            guard disk.size(of: file) != nil else { continue }
            let about = try Data(contentsOf: file)
            // A damaged one is no photo any more, and no reason to keep the hike as it was.
            guard var photo = try? JSONDecoder().decode(HikePhoto.self, from: about) else { continue }
            let old = photo
            photo.place(on: times)
            if photo == old { continue }
            try disk.write(JSONEncoder().encode(photo), to: file)
        }
    }

    /// The same where the recording has changed without being replaced, as of a hike that went on after it was over. It follows all of
    /// it again, so not for the main thread.
    public func placePhotos(of hike: HikeRecording.ID) throws {
        guard try disk.list(photos(hike))?.isEmpty == false else { return }
        while let found = times(of: hike) {
            let isDone = try Self.changes.withLock { _ in
                guard let recording = saved(hike), recording.endedAt != nil, let times = found.times else {
                    return true
                }
                guard version(of: recording) == found.version else { return false }
                try placePhotos(in: folder(of: recording), on: times)
                return true
            }
            if isDone { return }
        }
    }

    /// Removes what is left of photos that were being added or removed when the app was closed.
    public func tidyPhotos() {
        for hike in disk.contents(of: root) {
            guard let id = UUID(uuidString: hike.lastPathComponent) else { continue }
            Self.changes.withLock { _ in
                for folder in disk.contents(of: photos(id))
                where folder.pathExtension == "new" || disk.size(of: folder.appending(path: Self.aboutFile)) == nil {
                    try? disk.remove(folder)
                }
            }
        }
    }

    /// How many photos there are of all hikes, and how much room they take, bytes.
    public func allPhotos() -> (count: Int, bytes: Int) {
        var all = (count: 0, bytes: 0)
        for hike in disk.contents(of: root).compactMap({ UUID(uuidString: $0.lastPathComponent) }) {
            for photo in disk.contents(of: photos(hike)) where UUID(uuidString: photo.lastPathComponent) != nil {
                all.count += 1
                all.bytes += disk.contents(of: photo).reduce(0) { $0 + (disk.size(of: $1) ?? 0) }
            }
        }
        return all
    }
}

extension Error {
    /// The disk is full.
    public var isNoRoom: Bool {
        if (self as? CocoaError)?.code == .fileWriteOutOfSpace { return true }
        if let code = (self as? POSIXError)?.code, [.ENOSPC, .EDQUOT].contains(code) { return true }
        return ((self as NSError).userInfo[NSUnderlyingErrorKey] as? any Error)?.isNoRoom ?? false
    }
}
