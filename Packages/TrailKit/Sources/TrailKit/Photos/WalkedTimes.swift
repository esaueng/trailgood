import Foundation
import WaterKit

/// Where on a finished hike the hiker was at which time, to find the place of a photo. It never guesses: where GPS was missing and
/// the hiker walked on meanwhile, there is no place.
public struct WalkedTimes: Sendable, Equatable {
    /// The hiker was at one place of the line from one time to another.
    struct Stay: Sendable, Equatable {
        /// Unix seconds.
        var from, to: Double
        var place: Coordinate
        /// m from where the hike began.
        var along: Double
        /// What was between the stay before and this one.
        var after = Between.walk
    }

    enum Between: Sendable, Equatable {
        case walk
        /// No GPS for longer than it takes to draw the line on.
        case gap
        /// The hiker had stopped the recording.
        case pause
        case drive
    }

    /// This long before or after GPS knew the hiker's place, s, they can't be far from it. It is also how long GPS may be missing
    /// within the line.
    static let near = HikeTracker.Config().pathGap
    /// With both ends of a gap this close to each other, m, the hiker stood there: iOS sends no places to a phone that doesn't move.
    static let samePlace = 50.0
    /// But after longer than this, s, they can have gone somewhere and come back.
    static let longestStand = 1800.0
    /// A place by a photo's own location has to be this close to the line, m.
    static let besideLine = 50.0
    /// A photo's own location that is this far from where the hiker was at its time, m, says that its time is wrong, or that somebody
    /// else took it.
    static let elsewhere = 500.0
    /// A location is no use when it can be out by more than this, m.
    static let roughest = 100.0
    /// The line comes by the same place again when that is this much further along it, m.
    static let again = 100.0
    /// Two lines that are this close together are the same for a location, m.
    static let asClose = 20.0

    private(set) var stays: [Stay] = []

    init(stays: [Stay]) { self.stays = stays }

    /// For a photo: by the time it was taken, or else by its own location. Nil when neither says where on the hike it was.
    public func spot(of facts: PhotoFacts) -> PhotoSpot? {
        let own = facts.error ?? 0 <= Self.roughest ? facts.place : nil
        if let time = facts.takenAt, let spot = spot(at: time) {
            guard let own, own.distance(to: spot.place) > Self.elsewhere + (facts.error ?? 0) else { return spot }
        }
        return own.flatMap(spot(near:))
    }

    /// The same for a photo that is there already, when its hike has another recording now. What it said of its own place is gone, but
    /// for the place it got by that.
    public func spot(of photo: HikePhoto) -> PhotoSpot? {
        // Where the old recording had the hiker at that time says nothing against the new one.
        if let old = photo.spot, old.isByTime, let time = photo.takenAt, let spot = spot(at: time) { return spot }
        var spot = spot(of: PhotoFacts(takenAt: photo.takenAt, place: photo.spot?.place))
        if photo.spot?.isByTime == true { spot?.isByTime = true }
        return spot
    }

    // MARK: By time

    func spot(at time: Double) -> PhotoSpot? {
        var spot = place(at: time)
        spot?.isByTime = true
        return spot
    }

    private func place(at time: Double) -> PhotoSpot? {
        guard let first = stays.first, let last = stays.last else { return nil }
        if time < first.from { return first.from - time <= Self.near ? first.spot : nil }
        if time > last.to { return time - last.to <= Self.near ? last.spot : nil }
        // The last one that had begun by then.
        var (low, high) = (0, stays.count - 1)
        while low < high {
            let middle = (low + high + 1) / 2
            if stays[middle].from <= time { low = middle } else { high = middle - 1 }
        }
        let here = stays[low]
        guard time > here.to, low + 1 < stays.count else { return here.spot }
        return Self.spot(at: time, from: here, to: stays[low + 1])
    }

    private static func spot(at time: Double, from: Stay, to: Stay) -> PhotoSpot? {
        let (before, after, apart) = (time - from.to, to.from - time, from.place.distance(to: to.place))
        switch to.after {
        case .walk:
            let share = before / (before + after)
            return PhotoSpot(
                place: Coordinate(
                    latitude: from.place.latitude + share * (to.place.latitude - from.place.latitude),
                    longitude: from.place.longitude + share * (to.place.longitude - from.place.longitude)),
                along: from.along + share * (to.along - from.along))
        case .pause where apart <= samePlace, .gap where apart <= samePlace && before + after <= longestStand:
            return from.spot
        case .gap, .pause, .drive:
            return min(before, after) > near ? nil : before <= after ? from.spot : to.spot
        }
    }

    // MARK: By location

    /// The nearest place on the line. Where the hiker came by more than once nobody knows which time it was.
    func spot(near place: Coordinate) -> PhotoSpot? {
        var found: [(spot: PhotoSpot, away: Double)] = []
        func look(from: Stay, to: Stay) {
            // As on a flat map, which so short a piece is.
            let wide = cos(place.latitude * .pi / 180)
            func flat(_ other: Coordinate) -> (x: Double, y: Double) {
                ((other.longitude - place.longitude) * wide, other.latitude - place.latitude)
            }
            let (a, b) = (flat(from.place), flat(to.place))
            let (x, y) = (b.x - a.x, b.y - a.y)
            let length = x * x + y * y
            let share = length > 0 ? min(max(-(a.x * x + a.y * y) / length, 0), 1) : 0
            let spot = PhotoSpot(
                place: Coordinate(
                    latitude: from.place.latitude + share * (to.place.latitude - from.place.latitude),
                    longitude: from.place.longitude + share * (to.place.longitude - from.place.longitude)),
                along: from.along + share * (to.along - from.along))
            let away = spot.place.distance(to: place)
            if away <= Self.besideLine { found.append((spot, away)) }
        }
        for (index, stay) in stays.enumerated() {
            look(from: index > 0 && stay.after == .walk ? stays[index - 1] : stay, to: stay)
        }
        guard let best = found.min(by: { $0.away < $1.away }) else { return nil }
        let same = found.filter { $0.away <= best.away + Self.asClose }
        let first = same.map(\.spot.along).min() ?? 0
        if same.allSatisfy({ $0.spot.along - first <= Self.again }) { return best.spot }
        // The nearest place of the first time.
        var spot = same.filter { $0.spot.along - first <= Self.again }.min { $0.away < $1.away }?.spot ?? best.spot
        spot.isOnce = false
        return spot
    }
}

extension WalkedTimes.Stay {
    fileprivate var spot: PhotoSpot { PhotoSpot(place: place, along: along) }
}

/// The times of a hike, and of which recording of it they are.
public struct RecordedTimes: Sendable {
    public let version: HikeStore.Version
    /// Nil when that can't be read.
    public let times: WalkedTimes?
}

/// Notes them while a saved hike is followed again.
struct WalkedTimesFinder {
    private var stays: [WalkedTimes.Stay] = []
    private var hasDriven = false

    mutating func note(_ time: Double, _ tracker: HikeTracker) {
        // Once it turns out to be a drive, what it seemed to have walked since isn't part of the hike.
        if tracker.isDriving {
            if let end = tracker.endBeforeDrive { cut(at: end.at) }
            return hasDriven = true
        }
        // At the ends of a break, or for a fix that was no use, the last one is another one.
        guard let fix = tracker.lastFix, fix.t == time, let place = tracker.path.last?.last else { return }
        guard let last = stays.last else {
            return stays.append(.init(from: time, to: time, place: place, along: tracker.distance))
        }
        let isGap = time - last.to > WalkedTimes.near
        if place == last.place, !isGap, !hasDriven {
            stays[stays.count - 1].to = time
            stays[stays.count - 1].along = tracker.distance
        } else {
            stays.append(
                .init(
                    from: time, to: time, place: place, along: tracker.distance,
                    after: hasDriven ? .drive : isGap ? .gap : .walk))
        }
        hasDriven = false
    }

    private mutating func cut(at time: Double) {
        stays.removeAll { $0.from > time }
        if let index = stays.indices.last { stays[index].to = min(stays[index].to, time) }
    }

    /// - Parameter end: When the hike was over. What came then, such as a drive home, isn't part of it.
    mutating func times(until end: HikeTracker.End, pauses: [HikeRecording.Pause]) -> WalkedTimes {
        cut(at: end.at)
        // A break also where hardly any time is between its two ends, as the hiker can have gone anywhere by car.
        for index in stays.indices.dropFirst() where stays[index].after != .drive {
            let (from, to) = (stays[index - 1].to, stays[index].from)
            if pauses.contains(where: { $0.from >= from && $0.from < to }) { stays[index].after = .pause }
        }
        return WalkedTimes(stays: stays)
    }
}

extension HikeStore {
    /// Which recording of a hike is on the disk. One that came from the watch in its place is another.
    public struct Version: Sendable, Hashable {
        fileprivate var endedAt: Double?
        fileprivate var pauses: [HikeRecording.Pause]?
        // Of the file with the fixes. Another one in its place is never the same in all of these.
        fileprivate var number: UInt64 = 0
        fileprivate var bytes: Int64 = 0
        fileprivate var seconds = 0
        fileprivate var parts = 0
    }

    public func version(of recording: HikeRecording) -> Version {
        var version = Version(endedAt: recording.endedAt, pauses: recording.pauses)
        var info = stat()
        if stat(gpsFile(of: recording).path, &info) == 0 {
            (version.number, version.bytes) = (UInt64(info.st_ino), Int64(info.st_size))
            (version.seconds, version.parts) = (Int(info.st_mtimespec.tv_sec), Int(info.st_mtimespec.tv_nsec))
        }
        return version
    }

    /// Follows the whole recording again, so not for the main thread. Nil when the hike isn't there any more.
    public func times(of hike: HikeRecording.ID) -> RecordedTimes? {
        let read = Self.changes.withLock { _ -> (HikeRecording, Version, Data?)? in
            guard let recording = saved(hike) else { return nil }
            return (recording, version(of: recording), try? Data(contentsOf: gpsFile(of: recording)))
        }
        guard let (recording, version, gps) = read else { return nil }
        let lines = gps.flatMap { try? Self.readGPS($0) }
        return RecordedTimes(version: version, times: lines.map { Self.times(of: recording, $0.map(\.fix)) })
    }

    static func times(of recording: HikeRecording, _ fixes: [GPSFix]) -> WalkedTimes {
        var finder = WalkedTimesFinder()
        let tracker = replay(fixes, of: recording) { finder.note($0, $1) }
        return finder.times(until: tracker.end(at: recording.endedAt ?? .infinity), pauses: recording.pauses ?? [])
    }
}
