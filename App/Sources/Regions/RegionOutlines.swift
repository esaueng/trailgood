import Foundation
import TrailKit

/// Where the regions are, for the map of them. From public outlines of the counties, made by `scripts/make-regions.py`: the
/// index of the trails only knows a box around each.
struct RegionOutline: Sendable {
    let id: Region.ID
    /// Well inside, for its sign.
    let middle: Coordinate
    /// The border of each of its areas.
    let areas: [[Coordinate]]

    /// How far away `place` is, m. 0 inside.
    func distance(from place: Coordinate) -> Double {
        if areas.contains(where: { Self.has(place, in: $0) }) { return 0 }
        return areas.map { Self.distance(from: place, to: $0) }.min() ?? .infinity
    }

    private static func has(_ place: Coordinate, in ring: [Coordinate]) -> Bool {
        var isIn = false
        for (a, b) in zip(ring, ring.dropFirst()) where (a.latitude > place.latitude) != (b.latitude > place.latitude) {
            let share = (place.latitude - a.latitude) / (b.latitude - a.latitude)
            if place.longitude < a.longitude + share * (b.longitude - a.longitude) { isIn.toggle() }
        }
        return isIn
    }

    /// On flat ground around `place`, which is good enough for some miles.
    private static func distance(from place: Coordinate, to ring: [Coordinate]) -> Double {
        let (up, right) = (111_195.0, 111_195.0 * cos(place.latitude * .pi / 180))
        let points = ring.map {
            (x: ($0.longitude - place.longitude) * right, y: ($0.latitude - place.latitude) * up)
        }
        return zip(points, points.dropFirst()).map { a, b in
            let (dx, dy) = (b.x - a.x, b.y - a.y)
            let length = dx * dx + dy * dy
            let share = length > 0 ? min(max(-(a.x * dx + a.y * dy) / length, 0), 1) : 0
            return hypot(a.x + share * dx, a.y + share * dy)
        }.min() ?? .infinity
    }
}

extension RegionOutline {
    static let all = Bundle.main.url(forResource: "regions", withExtension: "geojson").map(read) ?? []

    static func read(_ url: URL) -> [RegionOutline] {
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) else {
            return []
        }
        return file.features.map { feature in
            func place(_ pair: [Double]) -> Coordinate { Coordinate(latitude: pair[1], longitude: pair[0]) }
            return RegionOutline(
                id: feature.properties.id, middle: place(feature.properties.at),
                areas: feature.geometry.coordinates.compactMap { $0.first?.map(place) })
        }
    }

    /// The region a place is in, or the nearest one within `reach`, m: the outlines are simple, and a pier or a beach can
    /// lie outside of them.
    static func region(at place: Coordinate, within reach: Double = 3000, of outlines: [Self] = all) -> Region.ID? {
        let near = outlines.map { ($0.id, $0.distance(from: place)) }.min { $0.1 < $1.1 }
        return near.flatMap { $0.1 <= reach ? $0.0 : nil }
    }

    private struct File: Decodable {
        struct Feature: Decodable {
            struct Properties: Decodable {
                let id: String
                let at: [Double]
            }
            struct Geometry: Decodable { let coordinates: [[[[Double]]]] }
            let properties: Properties
            let geometry: Geometry
        }
        let features: [Feature]
    }
}
