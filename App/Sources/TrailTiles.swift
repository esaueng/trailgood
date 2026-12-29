import MapLibre
import Synchronization
import TrailKit

/// Gives MapLibre the exact lines of the trails, one tile after the other, as it asks for them from its own threads. So the
/// map only waits for what is on the screen, and nobody follows it as it moves.
final class TrailTiles: NSObject, MLNComputedShapeSourceDataSource {
    static let near = MapSight.near
    /// From here on they are fetched, so that they are there in time.
    static let early = 11.5

    private let trails: Mutex<(lines: TrailsUpClose, only: Set<Hike.ID>?)>

    init(_ edition: Edition) { trails = Mutex((edition.upClose, nil)) }

    /// - Parameter only: The trails that are on the map, or nil for all.
    func use(_ edition: Edition, only: Set<Hike.ID>?) { trails.withLock { $0 = (edition.upClose, only) } }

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
        let (trails, only) = trails.withLock(\.self)
        let lines = trails.lines(inTile: Int(x), Int(y), zoom: Int(zoomLevel)).filter { line in
            only.map { line.trails.contains(where: $0.contains) } ?? true
        }
        return TrailLine.alike(lines).map { lines in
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
    private struct Look: Hashable {
        var trails: [Hike.ID]
        var mayBePrivate, isClosed, isShort: Bool
    }

    /// The lines that MapLibre can have as one. It keeps what it knows of each for every tile, so one by one they would
    /// take twice the memory of the whole app.
    static func alike(_ lines: [TrailLine]) -> [[TrailLine]] {
        let looks = Dictionary(grouping: lines) { line in
            Look(
                trails: line.trails, mayBePrivate: line.mayBePrivate, isClosed: line.isClosed, isShort: line.isShort)
        }
        return Array(looks.values)
    }

    /// For the rules of the layers. `ids` has all trails on it, each between two bars.
    var attributes: [String: Any] {
        ["ids": Self.mark(trails), "private": mayBePrivate, "closed": isClosed, "short": isShort]
    }

    /// The trails of a line on the map.
    static func trails(_ line: any MLNFeature) -> [Hike.ID] {
        (line.attribute(forKey: "ids") as? String)?.split(separator: "|").map(String.init) ?? []
    }

    static func mark(_ trails: [Hike.ID]) -> String { "|\(trails.joined(separator: "|"))|" }

    /// What isn't on any of these trails.
    static func rule(without trails: some Sequence<Hike.ID>) -> [NSPredicate] {
        trails.sorted().map { NSPredicate(format: "NOT (%@ IN ids)", mark([$0])) }
    }
}
