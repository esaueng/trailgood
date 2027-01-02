import Foundation

/// A photo of another hiker with its place on a trail.
public struct PlacedPhoto: Sendable, Hashable, Identifiable {
    public let photo: ListedPhoto
    /// How far one walks to it from the start, m, the shorter way if there are two. Nil where that can't be said: in a trail system, where
    /// nobody knows which way somebody goes, and on a trail with a closed part.
    public let fromStart: Double?
    public var id: ListedPhoto.ID { photo.id }
}

extension Hike {
    /// Those of them that are on this trail, in the order in which one comes by. Where there is more than one way to walk, those that are
    /// close together are next to each other.
    public func placed(_ photos: [ListedPhoto]) -> [PlacedPhoto] {
        guard !isOutline, !photos.isEmpty else { return [] }
        let paths = lines.filter { $0.count >= 2 }.map { TrailGraph.Edge($0) }
        // The trail can have been drawn anew since, but not that far away.
        let near = photos.filter { photo in
            paths.contains { ($0.nearest(to: photo.place)?.distance ?? .infinity) <= Self.photoReach }
        }
        guard !near.isEmpty else { return [] }
        if let course, let start, let offsets = near.along(course) {
            // A line that begins somewhere else says nothing about the start.
            let isFromStart = course.place(at: 0).distance(to: start) <= Self.photoReach
            return zip(near, offsets).sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }.map { photo, offset in
                let way = course.isClosed ? min(offset, course.length - offset) : offset
                return PlacedPhoto(photo: photo, fromStart: isFromStart ? way * course.scale : nil)
            }
        }
        if paths.count == 1 {
            let offsets = near.map { paths[0].nearest(to: $0.place)?.offset ?? 0 }
            return zip(near, offsets).sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }
                .map { PlacedPhoto(photo: $0.0, fromStart: nil) }
        }
        return near.nearestNext(from: start ?? paths[0].points[0]).map { PlacedPhoto(photo: $0, fromStart: nil) }
    }

    /// m.
    private static let photoReach = 100.0
}

extension [ListedPhoto] {
    /// Where one comes by each of them for the first time, m. Nil when one isn't along it at all.
    fileprivate func along(_ course: RouteCourse) -> [Double]? {
        var offsets: [Double] = []
        for photo in self {
            let passes = course.passes(near: photo.place, within: 100)
            guard let nearest = passes.map(\.distance).min() else { return nil }
            // Four decimals are up to 20 ft off, so on the way back it can seem nearer.
            offsets.append(passes.first { $0.distance <= nearest + 10 }?.offset ?? 0)
        }
        return offsets
    }

    /// Each time the one that is nearest to the one before.
    fileprivate func nearestNext(from place: Coordinate) -> [ListedPhoto] {
        var (left, sorted, place) = (self, [ListedPhoto](), place)
        while let next = left.indices.min(by: {
            (place.distance(to: left[$0].place), left[$0].id) < (place.distance(to: left[$1].place), left[$1].id)
        }) {
            let photo = left.remove(at: next)
            place = photo.place
            sorted.append(photo)
        }
        return sorted
    }
}
