import MapLibre
import Synchronization
import TrailKit

/// Gives MapLibre the exact lines of the trails, one tile after the other, as it asks for them from its own threads. So the
/// map only waits for what is on the screen, and nobody follows it as it moves.
final class TrailTiles: NSObject, MLNComputedShapeSourceDataSource {
    /// From here on 10 m, which an outline can be beside its trail, is more than a point. The lines of both are less than that
    /// apart here, so nobody sees the change.
    static let near = 12.0
    /// From here on they are fetched, so that they are there in time.
    static let early = 11.5

    private let trails: Mutex<TrailsUpClose>

    init(_ edition: Edition) { trails = Mutex(edition.upClose) }

    func use(_ edition: Edition) { trails.withLock { $0 = edition.upClose } }

    @MainActor func source(_ id: String, in style: MapLayers) -> MLNComputedShapeSource {
        let source = MLNComputedShapeSource(
            identifier: id, dataSource: self,
            options: [
                .minimumZoomLevel: TrailsUpClose.level, .maximumZoomLevel: 16, .clipsCoordinates: true,
                .simplificationTolerance: 0.2,
            ])
        style.style.addSource(source)
        return source
    }

    func featuresInTileAt(x: UInt, y: UInt, zoomLevel: UInt) -> [any MLNShape & MLNFeature] {
        let trails = trails.withLock(\.self)
        let lines = trails.lines(inTile: Int(x), Int(y), zoom: Int(zoomLevel))
        return Dictionary(grouping: lines, by: \.look).values.map { lines in
            let feature = MLNMultiPolylineFeature(
                polylines: lines.map { line in
                    let points = line.points.map(\.location)
                    return MLNPolyline(coordinates: points, count: UInt(points.count))
                })
            feature.attributes = lines[0].attributes
            return feature
        }
    }
}

extension TrailLine {
    /// What makes two lines look the same and stand for the same.
    fileprivate struct Look: Hashable {
        var trails: [Hike.ID]
        var mayBePrivate: Bool
    }
    fileprivate var look: Look { Look(trails: trails, mayBePrivate: mayBePrivate) }

    /// For the rules of the layers: `id` is the trail that a tap opens, and `ids` has all of them, each between two bars.
    var attributes: [String: Any] {
        ["id": trails.first ?? "", "ids": Self.mark(trails), "private": mayBePrivate]
    }

    static func mark(_ trails: [Hike.ID]) -> String { "|\(trails.joined(separator: "|"))|" }

    /// What isn't on any of these trails.
    static func rule(without trails: some Sequence<Hike.ID>) -> [NSPredicate] {
        trails.sorted().map { NSPredicate(format: "NOT (%@ IN ids)", mark([$0])) }
    }
}
