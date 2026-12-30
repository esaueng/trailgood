import CoreGraphics
import Foundation
import TrailKit

/// What the full map shows: a place in the middle of the screen, and how close it is. North is up.
struct MapCamera: Equatable, Sendable {
    var middle: WorldPoint
    /// One more is twice as close.
    var zoom: Double

    /// How wide the whole world is, points.
    static func world(at zoom: Double) -> Double { 256 * exp2(zoom) }
    var world: Double { Self.world(at: zoom) }

    func point(_ place: WorldPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: (place.x - middle.x) * world + size.width / 2, y: (place.y - middle.y) * world + size.height / 2)
    }

    func place(at point: CGPoint, in size: CGSize) -> WorldPoint {
        WorldPoint(
            x: middle.x + (point.x - size.width / 2) / world, y: middle.y + (point.y - size.height / 2) / world)
    }

    /// How far one point on the screen is at a place, m.
    static func metres(ofPointAt place: WorldPoint, zoom: Double) -> Double {
        MapTrails.earth * cos(place.coordinate.latitude * .pi / 180) / world(at: zoom)
    }
    var metres: Double { Self.metres(ofPointAt: middle, zoom: zoom) }

    /// The zoom at which a point is so many meters there.
    static func zoom(metres: Double, at place: WorldPoint) -> Double {
        log2(MapTrails.earth * cos(place.coordinate.latitude * .pi / 180) / (256 * max(metres, 0.01)))
    }

    /// Closer to a place on the screen that stays where it is.
    func zoomed(to zoom: Double, around point: CGPoint, in size: CGSize) -> MapCamera {
        let place = place(at: point, in: size)
        var new = MapCamera(middle: middle, zoom: zoom)
        new.middle.x = place.x - (point.x - size.width / 2) / new.world
        new.middle.y = place.y - (point.y - size.height / 2) / new.world
        return new
    }

    // MARK: Limits

    /// All of the state with a little around it.
    static let state = (
        least: WorldPoint(Coordinate(latitude: 48.35, longitude: -90.6)),
        most: WorldPoint(Coordinate(latitude: 41.6, longitude: -82.1))
    )
    /// Half a meter for each point in the middle of the state.
    static let closest = 17.75

    /// The zoom at which all of the state is on the screen.
    static func farthest(_ size: CGSize) -> Double {
        let across = min(
            max(size.width, 1) / (state.most.x - state.least.x), max(size.height, 1) / (state.most.y - state.least.y))
        // Where pictures are drawn, so that it is sharp too.
        return (log2(across / 256) * MapPictureID.steps).rounded(.down) / MapPictureID.steps
    }

    static func wholeState(_ size: CGSize) -> MapCamera {
        MapCamera(
            middle: WorldPoint(x: (state.least.x + state.most.x) / 2, y: (state.least.y + state.most.y) / 2),
            zoom: farthest(size)
        ).limited(size)
    }

    /// Roughly where Michigan is. A map of all of it has little room for names, and none for the towns of others.
    static func isInState(_ place: WorldPoint) -> Bool {
        var isIn = false
        for (a, b) in zip(outline, outline.dropFirst() + [outline[0]]) where (a.y > place.y) != (b.y > place.y) {
            if place.x < a.x + (place.y - a.y) / (b.y - a.y) * (b.x - a.x) { isIn.toggle() }
        }
        return isIn
    }
    private static let outline: [WorldPoint] = [
        (41.7, -87.2), (41.76, -84.8), (41.7, -83.4), (42.02, -83.12), (42.3, -83.09), (42.34, -83.0), (42.6, -82.5),
        (43.0, -82.41),
        (45.0, -82.4), (46.0, -83.4), (46.2, -84.1), (46.52, -84.33), (46.5, -84.6), (47.2, -85.5), (48.4, -88.2),
        (48.0, -89.6), (46.7, -90.5), (46.5, -90.42), (46.08, -89.1), (45.98, -88.6), (45.8, -88.1), (45.35, -87.85),
        (45.1, -87.62), (44.6, -87.0),
    ].map { WorldPoint(Coordinate(latitude: $0.0, longitude: $0.1)) }

    /// The nearest to it that there is a map for. The edge of the screen stays at the edge of the state, so from the farthest
    /// away it is in the middle.
    func limited(_ size: CGSize) -> MapCamera {
        let zoom = min(max(zoom, Self.farthest(size)), Self.closest)
        let world = Self.world(at: zoom)
        // The scale and a button lie at the bottom, so all of Michigan is a little higher.
        func between(_ least: Double, _ most: Double, _ value: Double, _ half: Double, up: Double = 0) -> Double {
            least + half < most - half
                ? min(max(value, least + half), most - half)
                : (least + most) / 2 + min(up / world, half - (most - least) / 2)
        }
        let (least, most) = Self.state
        return MapCamera(
            middle: WorldPoint(
                x: between(least.x, most.x, middle.x, size.width / 2 / world),
                y: between(least.y, most.y, middle.y, size.height / 2 / world, up: 10)), zoom: zoom)
    }

    /// With the middle on a whole pixel, so that pictures of the map are as sharp as they were drawn.
    func onPixels(_ scale: Double) -> MapCamera {
        let pixels = world * scale
        return MapCamera(
            middle: WorldPoint(x: (middle.x * pixels).rounded() / pixels, y: (middle.y * pixels).rounded() / pixels),
            zoom: zoom)
    }
}

/// One picture of the map: a square of the world, drawn for one zoom.
struct MapPictureID: Hashable, Sendable {
    /// So many of them are one zoom. Only at these pictures are drawn, so that one can be used again.
    static let steps = 8.0

    let step: Int32
    let square: MapTileID

    var zoom: Double { Double(step) / Self.steps }

    static func step(_ zoom: Double) -> Int32 { Int32((min(max(zoom, 0), 24) * steps).rounded()) }

    /// Those that a view needs, the ones in the middle first.
    /// - Parameter margin: So many points around the screen too.
    static func covering(_ camera: MapCamera, step: Int32, size: CGSize, margin: Double = 0) -> [MapPictureID] {
        let zoom = Double(step) / steps
        let level = min(Int(zoom.rounded()), MapTileID.closest)
        let (a, b) = (
            camera.place(at: CGPoint(x: -margin, y: -margin), in: size),
            camera.place(at: CGPoint(x: size.width + margin, y: size.height + margin), in: size)
        )
        let (first, last) = (MapTileID(zoom: level, at: a), MapTileID(zoom: level, at: b))
        // Never more than a few screens, whatever the numbers are.
        guard last.x >= first.x, last.y >= first.y, last.x - first.x < 12, last.y - first.y < 12 else { return [] }
        var all: [(id: MapPictureID, distance: Double)] = []
        for x in first.x...last.x {
            for y in first.y...last.y {
                guard let square = MapTileID(zoom: level, x: x, y: y) else { continue }
                let (dx, dy) = (
                    square.corner.x + square.width / 2 - camera.middle.x,
                    square.corner.y + square.width / 2 - camera.middle.y
                )
                all.append((MapPictureID(step: step, square: square), dx * dx + dy * dy))
            }
        }
        return all.sorted { $0.distance < $1.distance }.map(\.id)
    }

    /// Where it is in the world as it is drawn, in whole pixels: two pictures side by side leave no gap.
    func pixels(_ scale: Double) -> CGRect {
        let world = MapCamera.world(at: zoom) * scale
        let (corner, width) = (square.corner, square.width)
        let (left, top) = ((corner.x * world).rounded(), (corner.y * world).rounded())
        return CGRect(
            x: left, y: top, width: ((corner.x + width) * world).rounded() - left,
            height: ((corner.y + width) * world).rounded() - top)
    }
}
