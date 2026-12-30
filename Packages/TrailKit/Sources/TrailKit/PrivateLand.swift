import Foundation

/// Where the trails around a route are on land that may be private. They belong to several hikes, and the data says it of
/// some of them only.
struct PrivateLand: Sendable, Hashable {
    /// A straight piece of a trail, between two of its points.
    private struct Piece: Hashable {
        var from, to: Coordinate
        var isPrivate: Bool
    }
    private struct Cell: Hashable { var x, y: Int }

    /// The pieces in each square of the map, so that only a few are looked at.
    private var pieces: [Cell: [Piece]] = [:]
    /// Of a square, degrees. About 200 m from south to north.
    private static let size = 0.002
    /// How far a point may be from a piece, m. It is the rounding of a file.
    private static let slack = 0.1
    /// The same in degrees, and more than that at any place where someone hikes.
    private static let margin = 5e-6

    /// - Parameter trails: The trails on such land, and the others around the route.
    init(_ trails: [[Coordinate]], others: [[Coordinate]]) {
        guard !trails.isEmpty else { return }
        add(trails, isPrivate: true)
        add(others, isPrivate: false)
    }

    /// Its pieces, to make the same again on another device.
    var parts: (trails: [[Coordinate]], others: [[Coordinate]]) {
        let all = Set(pieces.values.joined())
        func lines(_ isPrivate: Bool) -> [[Coordinate]] {
            all.filter { $0.isPrivate == isPrivate }.map { [$0.from, $0.to] }
                .sorted { ($0[0].longitude, $0[0].latitude) < ($1[0].longitude, $1[0].latitude) }
        }
        return (lines(true), lines(false))
    }

    private mutating func add(_ trails: [[Coordinate]], isPrivate: Bool) {
        for (a, b) in trails.lazy.flatMap({ zip($0, $0.dropFirst()) }) where a != b {
            let piece = Piece(from: a, to: b, isPrivate: isPrivate)
            let first = Self.cell(
                min(a.latitude, b.latitude) - Self.margin, min(a.longitude, b.longitude) - Self.margin)
            let last = Self.cell(max(a.latitude, b.latitude) + Self.margin, max(a.longitude, b.longitude) + Self.margin)
            for x in first.x...last.x {
                for y in first.y...last.y { pieces[Cell(x: x, y: y), default: []].append(piece) }
            }
        }
    }

    private static func cell(_ latitude: Double, _ longitude: Double) -> Cell {
        Cell(x: Int((longitude / size).rounded(.down)), y: Int((latitude / size).rounded(.down)))
    }

    /// Whether the straight line from `a` to `b` is on such a trail. All of it is on one piece then: a trail that only
    /// crosses it has one point there. Where another trail is just beside it, the one that is closer counts.
    private func has(_ a: Coordinate, _ b: Coordinate) -> Bool {
        let middle = Self.cell((a.latitude + b.latitude) / 2, (a.longitude + b.longitude) / 2)
        var (inDoubt, other) = (Double.infinity, Double.infinity)
        for piece in pieces[middle] ?? [] {
            guard let first = Self.distance(from: piece, to: a), let second = Self.distance(from: piece, to: b) else {
                continue
            }
            let distance = max(first, second)
            if piece.isPrivate { inDoubt = min(inDoubt, distance) } else { other = min(other, distance) }
        }
        // Where they are the same, but for the last digits of the sum, nobody doubts it of the other one.
        return inDoubt < other - 1e-6
    }

    /// How far `place` is from a piece, also past its ends, m, or nil when it isn't on it. On a flat map, which is exact
    /// enough for a piece of a trail.
    private static func distance(from piece: Piece, to place: Coordinate) -> Double? {
        let metres = 111_195.0
        let across = metres * cos(piece.from.latitude * .pi / 180)
        func flat(_ c: Coordinate) -> (x: Double, y: Double) {
            ((c.longitude - piece.from.longitude) * across, (c.latitude - piece.from.latitude) * metres)
        }
        let (end, point) = (flat(piece.to), flat(place))
        let length = (end.x * end.x + end.y * end.y).squareRoot()
        let along = min(max((point.x * end.x + point.y * end.y) / length, 0), length) / length
        let (x, y) = (point.x - along * end.x, point.y - along * end.y)
        let distance = (x * x + y * y).squareRoot()
        return distance < slack ? distance : nil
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
    /// Of the rest nobody may say that it is public. The parts of a route on no trail we know are among the first too: nobody
    /// knows whose land that is.
    public func byLand(_ lines: [[Coordinate]]) -> (rest: [[Coordinate]], mayBePrivate: [[Coordinate]]) {
        guard let privateLand else { return mayBePrivate == nil ? (lines, []) : ([], lines) }
        let parts = lines.map(privateLand.split)
        return (parts.flatMap(\.rest), parts.flatMap(\.mayBePrivate))
    }
}
