import Foundation

/// A square of the map: all of the world at zoom 0, and four squares for each at every zoom after that.
public struct MapTileID: Hashable, Sendable {
    /// No file has more.
    public static let closest = 24

    public let zoom: Int
    public let x: Int32
    public let y: Int32

    /// Nil for one that isn't in the world.
    public init?(zoom: Int, x: Int32, y: Int32) {
        guard (0...Self.closest).contains(zoom), x >= 0, y >= 0, x < 1 << Int32(zoom), y < 1 << Int32(zoom) else {
            return nil
        }
        (self.zoom, self.x, self.y) = (zoom, x, y)
    }

    private init(_ zoom: Int, _ x: Int32, _ y: Int32) { (self.zoom, self.x, self.y) = (zoom, x, y) }

    /// The square at this zoom that has a place in it.
    public init(zoom: Int, at place: WorldPoint) {
        let zoom = min(max(zoom, 0), Self.closest)
        let size = Double(Int32(1) << Int32(zoom))
        func index(_ share: Double) -> Int32 {
            // Never a number that doesn't fit, whatever the place is.
            Int32(min(max((share * size).rounded(.down), 0), size - 1))
        }
        self.init(zoom, index(place.x.isFinite ? place.x : 0), index(place.y.isFinite ? place.y : 0))
    }

    /// The one that this one is a part of. Itself, when that is as far out already.
    public func parent(at zoom: Int) -> MapTileID {
        let shift = Int32(self.zoom - min(max(zoom, 0), self.zoom))
        return MapTileID(self.zoom - Int(shift), x >> shift, y >> shift)
    }

    /// Its upper left corner, and how wide it is, of the width of the world.
    public var corner: WorldPoint { WorldPoint(x: Double(x) * width, y: Double(y) * width) }
    public var width: Double { 1 / Double(Int32(1) << Int32(zoom)) }

    /// How PMTiles counts them: through all zooms, along a Hilbert curve in each.
    var number: UInt64 {
        var number = ((UInt64(1) << UInt64(2 * zoom)) - 1) / 3
        var (x, y) = (UInt32(bitPattern: x), UInt32(bitPattern: y))
        var side = zoom > 0 ? UInt32(1) << UInt32(zoom - 1) : 0
        while side > 0 {
            let (right, down) = (x & side != 0, y & side != 0)
            number += UInt64(side) * UInt64(side) * UInt64((right ? 3 : 0) ^ (down ? 1 : 0))
            if !down {
                // Only the bits below `side` are looked at from here on, so what is above may wrap.
                if right { (x, y) = (side &- 1 &- x, side &- 1 &- y) }
                swap(&x, &y)
            }
            side >>= 1
        }
        return number
    }
}

/// A place on the flat map of the world, in the projection that all such maps use. From the upper left corner, as a share of its
/// width.
public struct WorldPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) { (self.x, self.y) = (x, y) }

    public init(_ place: Coordinate) {
        let sine = min(max(sin(place.latitude * .pi / 180), -0.9999), 0.9999)
        self.init(x: place.longitude / 360 + 0.5, y: 0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi))
    }

    public var coordinate: Coordinate {
        Coordinate(latitude: atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi, longitude: x * 360 - 180)
    }
}
