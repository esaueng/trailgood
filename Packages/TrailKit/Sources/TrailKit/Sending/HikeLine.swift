import Foundation

/// The line of a hike as it goes to TrailGood: pieces of places, and nothing else. No name, no trail, no time, no height, no
/// speed, no accuracy, and nothing about the hiker, the iPhone or the app.
///
/// The service in `share/` checks the same limits.
public struct HikeLine: Sendable, Hashable, Codable {
    /// The number of this kind of body. Another kind gets another number.
    static let format = 1
    /// Less than this isn't worth looking at, and tells more about the hiker than about a trail, m.
    public static let shortest = 400.0
    static let mostPieces = 200
    static let mostPoints = 20_000
    /// Michigan with a margin. TrailGood has no other trails.
    static let latitudes = 41.6...48.4
    static let longitudes = -90.6...(-82.0)

    /// Each has at least two places, with five decimals. That is about a meter.
    public let pieces: [[Coordinate]]

    /// Neither the way the hiker went nor in which order: each piece begins at its southern end, and the southernmost piece
    /// is the first.
    init(_ pieces: [[Coordinate]]) {
        self.pieces = pieces.compactMap { piece in
            var line: [Coordinate] = []
            for place in piece.map(Self.rounded) where place != line.last { line.append(place) }
            guard line.count >= 2 else { return nil }
            return Self.isBefore(line, line.reversed()) ? line : line.reversed()
        }
        .sorted(by: Self.isBefore)
    }

    /// m.
    public var length: Double { pieces.reduce(0) { $0 + $1.length } }

    var isInMichigan: Bool {
        pieces.joined().allSatisfy {
            Self.latitudes.contains($0.latitude) && Self.longitudes.contains($0.longitude)
        }
    }

    /// Exactly what is sent. Written by hand, so that every place has five decimals and nothing can get in unseen.
    public var body: Data {
        let pieces = pieces.map { piece in
            "[\(piece.map { "[\(Self.text($0.latitude)),\(Self.text($0.longitude))]" }.joined(separator: ","))]"
        }
        return Data("{\"format\":\(Self.format),\"pieces\":[\(pieces.joined(separator: ","))]}".utf8)
    }

    private static func steps(_ degrees: Double) -> Int { Int((degrees * 100_000).rounded()) }

    static func rounded(_ place: Coordinate) -> Coordinate {
        Coordinate(
            latitude: Double(steps(place.latitude)) / 100_000, longitude: Double(steps(place.longitude)) / 100_000)
    }

    static func text(_ degrees: Double) -> String {
        let steps = steps(degrees)
        let decimals = String(abs(steps) % 100_000)
        return (steps < 0 ? "-" : "") + "\(abs(steps) / 100_000)."
            + String(repeating: "0", count: 5 - decimals.count) + decimals
    }

    private static func isBefore(_ a: [Coordinate], _ b: [Coordinate]) -> Bool {
        a.lexicographicallyPrecedes(b) { ($0.latitude, $0.longitude) < ($1.latitude, $1.longitude) }
    }
}

extension [Coordinate] {
    /// m.
    var length: Double { zip(self, dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }
}
