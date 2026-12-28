import Foundation

/// Where the trails around a route are on land that may be private. They belong to several hikes, and the data says it of
/// some of them only.
struct PrivateLand: Sendable, Hashable {
    /// A straight piece of such a trail, between two of its points.
    private struct Piece: Hashable { var from, to: Coordinate }
    private struct Cell: Hashable { var x, y: Int }

    /// The pieces in each square of the map, so that only a few are looked at.
    private var pieces: [Cell: [Piece]] = [:]
    /// Of a square, degrees. About 200 m from south to north.
    private static let size = 0.002
    /// How far a point may be beside a piece, m. It is the rounding of a file.
    private static let slack = 0.1

    init(_ trails: [[Coordinate]]) {
        for (a, b) in trails.lazy.flatMap({ zip($0, $0.dropFirst()) }) where a != b {
            let first = Self.cell(min(a.latitude, b.latitude) - 1e-6, min(a.longitude, b.longitude) - 1e-6)
            let last = Self.cell(max(a.latitude, b.latitude) + 1e-6, max(a.longitude, b.longitude) + 1e-6)
            for x in first.x...last.x {
                for y in first.y...last.y { pieces[Cell(x: x, y: y), default: []].append(Piece(from: a, to: b)) }
            }
        }
    }

    private static func cell(_ latitude: Double, _ longitude: Double) -> Cell {
        Cell(x: Int((longitude / size).rounded(.down)), y: Int((latitude / size).rounded(.down)))
    }

    /// Whether all of the straight line from `a` to `b` is on one piece. A trail that only crosses it has one point there.
    private func has(_ a: Coordinate, _ b: Coordinate) -> Bool {
        let middle = Self.cell((a.latitude + b.latitude) / 2, (a.longitude + b.longitude) / 2)
        return pieces[middle]?.contains { Self.isOn($0, a) && Self.isOn($0, b) } ?? false
    }

    /// On a flat map, which is exact enough for a piece of a trail.
    private static func isOn(_ piece: Piece, _ place: Coordinate) -> Bool {
        let metres = 111_195.0
        let across = metres * cos(piece.from.latitude * .pi / 180)
        func flat(_ c: Coordinate) -> (x: Double, y: Double) {
            ((c.longitude - piece.from.longitude) * across, (c.latitude - piece.from.latitude) * metres)
        }
        let (end, point) = (flat(piece.to), flat(place))
        let length = (end.x * end.x + end.y * end.y).squareRoot()
        let along = (point.x * end.x + point.y * end.y) / length
        return along > -slack && along < length + slack && abs(point.x * end.y - point.y * end.x) / length < slack
    }

    /// `line` has the points of the trails, but for its ends, which can be anywhere on them.
    func split(_ line: [Coordinate]) -> (rest: [[Coordinate]], mayBePrivate: [[Coordinate]]) {
        var parts: (rest: [[Coordinate]], mayBePrivate: [[Coordinate]]) = ([], [])
        var part: [Coordinate] = []
        var isPrivate = false
        func end() {
            guard part.count >= 2 else { return }
            if isPrivate { parts.mayBePrivate.append(part) } else { parts.rest.append(part) }
        }
        for (a, b) in zip(line, line.dropFirst()) {
            let isThis = has(a, b)
            if part.isEmpty || isThis != isPrivate {
                end()
                (part, isPrivate) = ([a], isThis)
            }
            part.append(b)
        }
        end()
        return parts
    }
}

extension Hike {
    /// Parts `lines`, which are on the trails of this hike or route, by whether the data says that the land may be private.
    /// Of the rest nobody may say that it is public.
    public func byLand(_ lines: [[Coordinate]]) -> (rest: [[Coordinate]], mayBePrivate: [[Coordinate]]) {
        guard let privateLand else { return mayBePrivate == nil ? (lines, []) : ([], lines) }
        let parts = lines.map(privateLand.split)
        return (parts.flatMap(\.rest), parts.flatMap(\.mayBePrivate))
    }
}
