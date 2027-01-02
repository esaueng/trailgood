import Foundation
import WaterKit

/// Estimated heights along trails, as `trails-<region>-*.json` has them: from a height model, and not measured there.
///
/// They stay in the short form they come in until someone asks, so a hike with heights opens as quickly as one without.
public struct TrailHeights: Sendable {
    /// The lines of one hike and the text with their heights. The lines share their memory with those of the hike.
    fileprivate struct Part: Sendable {
        var lines: [[Coordinate]]
        /// Nil when the data has nothing for them: they are there, and their heights are not known.
        var text: String?

        var heights: [[Float]?]? { text.flatMap { TrailHeights.decode($0, lines: lines.count) } }
    }

    fileprivate var parts: [Part]

    /// What it is made of, to make the same again on another device. No lines where they are those of `hike`.
    func pieces(on hike: Hike) -> [(lines: [[Coordinate]]?, text: String?)] {
        parts.map { ($0.lines == hike.lines ? nil : $0.lines, $0.text) }
    }

    init(pieces: [(lines: [[Coordinate]]?, text: String?)], on hike: Hike) {
        parts = pieces.map { Part(lines: $0.lines ?? hike.lines, text: $0.text) }
    }

    /// - Parameter text: What the data has for these lines: a text for each, with a space between two.
    init(lines: [[Coordinate]], text: String) { parts = [Part(lines: lines, text: text)] }

    /// Those of several hikes, for a route over their trails. The trails of one without heights are among them as unknown, so
    /// that nothing takes the heights of a trail beside them for theirs. Nil when no hike has any.
    init?(of hikes: some Sequence<Hike>) {
        var isAnyKnown = false
        parts = hikes.flatMap { hike in
            guard let heights = hike.heights else { return [Part(lines: hike.lines, text: nil)] }
            isAnyKnown = true
            return heights.parts
        }
        if !isAnyKnown { return nil }
    }

    /// Metres above sea level at even steps along each line, both ends included. Nil for a line whose heights are not known,
    /// and for all of them when this isn't what the data promises.
    static func decode(_ text: String, lines count: Int) -> [[Float]?]? { decode(bytes: text.utf8, lines: count) }

    /// Far more heights than a line has: 20 m apart, it would be longer than Michigan. Only a damaged text has more.
    static let most = 1 << 15
    /// And than all lines of a hike have together.
    static let mostInAll = 1 << 17

    static func decode(bytes: some Sequence<UInt8>, lines count: Int) -> [[Float]?]? {
        var lines: [[Float]?] = []
        lines.reserveCapacity(count)
        var line: [Float] = []
        var total = 0
        var (height, value, shift) = (0, 0, 0)
        /// Ends a line. One height alone would not say where it is.
        func end() -> Bool {
            guard shift == 0, line.count != 1 else { return false }
            lines.append(line.isEmpty ? nil : line)
            (line, height) = ([], 0)
            return true
        }
        for byte in bytes {
            if byte == UInt8(ascii: " ") {
                // Another line follows, so there has to be one that it can be of.
                guard end(), lines.count < count else { return nil }
                continue
            }
            let bits = Int(byte) - 63
            // No height needs more, and on a watch a number has only 32 bits.
            guard (0..<64).contains(bits), shift <= 15 else { return nil }
            value |= (bits & 0x1F) << shift
            shift += 5
            guard bits < 0x20 else { continue }
            height += value & 1 == 1 ? ~(value >> 1) : value >> 1
            (value, shift) = (0, 0)
            guard possible.contains(height), line.count < most, total < mostInAll else { return nil }
            total += 1
            line.append(Float(height) / 2)
        }
        guard end(), lines.count == count else { return nil }
        return lines
    }

    /// On land, in half metres.
    private static let possible = -1_000...18_000

    // MARK: Along a line

    /// How far beside a trail a place can be and still have its height, m. A gap at a junction is up to `TrailGraph.snap`
    /// long, and two trails that are as far apart as that count as one.
    private static let reach = 1.5 * TrailGraph.snap

    /// The heights of `places` along `line`, which is on these trails. Nil when one of them isn't, or its height is not known,
    /// and when `line` has a metre between them whose height is not known.
    func heights(at places: [Coordinate], along line: [Coordinate]) -> [Float]? {
        guard let first = places.first else { return nil }
        let grid = Grid(parts, around: Bounds(line), middle: first)
        var heights: [Float] = []
        heights.reserveCapacity(places.count)
        for place in places {
            guard let height = grid.height(at: place) else { return nil }
            heights.append(height)
        }
        return grid.hasUnknown && !grid.isKnown(along: line) ? nil : heights
    }

    /// The height of the trail that is nearest to each place. Nil for a place that is further than `limit` from all of them, m,
    /// and where the height isn't known. No trail further than twice `reach` is looked at. For where somebody has walked: GPS is never right on the trail.
    func heights(near places: [Coordinate?], within limit: Double) -> [Float?] {
        let known = places.compactMap(\.self)
        guard let first = known.first else { return places.map { _ in nil } }
        let area = Bounds(known)
        let grid = Grid(parts, around: area, middle: first)
        let edges = parts.flatMap(\.lines).filter { $0.count >= 2 && area.meets(Bounds($0), margin: limit) }.map(
            TrailGraph.Edge.init)
        return places.map { place in
            guard let place else { return nil }
            var best: (distance: Double, coordinate: Coordinate)?
            for edge in edges {
                if let near = edge.nearest(to: place, within: best?.distance ?? limit) {
                    best = (near.distance, near.point)
                }
            }
            return best.flatMap { grid.height(at: $0.coordinate) }
        }
    }

    /// The pieces of the trails near a line, on a flat map in metres, and which of them are near a place.
    private struct Grid {
        private struct Cell: Hashable { var x, y: Int32 }
        /// From one place to another, with the heights at both. NaN when they are not known.
        private struct Piece {
            var x, y, dx, dy: Double
            var from, to: Float
        }
        /// More than `reach`, m, so that whatever is near a place is in its cell or in one beside that.
        private static let size = 40.0
        private static let metre = 180 / (.pi * Geo.earthRadius)

        private let middle: Coordinate
        private let narrow: Double
        private var pieces: [Piece] = []
        private var cells: [Cell: [Int32]] = [:]
        /// Whether there is a trail near the line whose heights are not known. Hardly ever.
        private(set) var hasUnknown = false

        init(_ parts: [Part], around area: Bounds, middle: Coordinate) {
            self.middle = middle
            narrow = cos(middle.latitude * .pi / 180)
            for part in parts {
                let near = part.lines.indices.filter { area.meets(Bounds(part.lines[$0]), margin: 2 * reach) }
                guard !near.isEmpty else { continue }
                let heights = part.heights
                for index in near { add(part.lines[index], heights?[index], in: area) }
            }
        }

        private func flat(_ place: Coordinate) -> (x: Double, y: Double) {
            (
                (place.longitude - middle.longitude) * narrow / Self.metre,
                (place.latitude - middle.latitude) / Self.metre
            )
        }

        private mutating func add(_ line: [Coordinate], _ heights: [Float]?, in area: Bounds) {
            let points = line.map(flat)
            var along = [0.0]
            along.reserveCapacity(points.count)
            for (a, b) in zip(points, points.dropFirst()) {
                along.append(along[along.count - 1] + hypot(b.x - a.x, b.y - a.y))
            }
            guard let length = along.last, length > 0 else { return }
            if heights == nil { hasUnknown = true }
            let steps = Double((heights?.count ?? 1) - 1)
            func height(_ offset: Double) -> Float {
                guard let heights else { return .nan }
                let at = min(max(offset / length, 0), 1) * steps
                let index = min(Int(at), heights.count - 2)
                return heights[index] + Float(at - Double(index)) * (heights[index + 1] - heights[index])
            }
            let step = heights == nil ? length : length / steps
            // At each bend and at each height: between those both go straight.
            var next = 1
            for i in 1..<points.count where along[i] > along[i - 1] {
                let (a, b) = (points[i - 1], points[i])
                let whole = along[i] - along[i - 1]
                func place(_ offset: Double) -> (x: Double, y: Double) {
                    let share = (offset - along[i - 1]) / whole
                    return (a.x + share * (b.x - a.x), a.y + share * (b.y - a.y))
                }
                var from = along[i - 1]
                while from < along[i] {
                    while Double(next) * step <= from + 0.001 { next += 1 }
                    let to = min(Double(next) * step, along[i])
                    let (p, q) = (place(from), place(to))
                    add(Piece(x: p.x, y: p.y, dx: q.x - p.x, dy: q.y - p.y, from: height(from), to: height(to)))
                    from = to
                }
            }
        }

        private mutating func add(_ piece: Piece) {
            let index = Int32(pieces.count)
            pieces.append(piece)
            // No longer than a cell when the heights are known, so its ends tell where it is.
            let steps = Int(max(abs(piece.dx), abs(piece.dy)) / Self.size) + 1
            for step in 0...steps {
                let share = Double(step) / Double(steps)
                let cell = Self.cell(piece.x + share * piece.dx, piece.y + share * piece.dy)
                if cells[cell]?.last != index { cells[cell, default: []].append(index) }
            }
        }

        private static func cell(_ x: Double, _ y: Double) -> Cell {
            Cell(x: Int32((x / size).rounded(.down)), y: Int32((y / size).rounded(.down)))
        }

        /// Whether no metre of a line is on a trail whose heights are not known. It is looked up in the middle of each half metre,
        /// as the ends of one can be where that trail only begins.
        func isKnown(along line: [Coordinate]) -> Bool {
            zip(line, line.dropFirst()).allSatisfy { a, b in
                let ((x, y), (toX, toY)) = (flat(a), flat(b))
                let halves = Int((hypot(toX - x, toY - y) * 2).rounded(.up))
                return (0..<halves).allSatisfy { half in
                    let share = (Double(half) + 0.5) / Double(halves)
                    return height(x: x + share * (toX - x), y: y + share * (toY - y)) != nil
                }
            }
        }

        func height(at place: Coordinate) -> Float? {
            let (x, y) = flat(place)
            return height(x: x, y: y)
        }

        /// On the nearest piece. Of two that are as near, as where two hikes share a trail, one whose height is known.
        private func height(x: Double, y: Double) -> Float? {
            let middle = Self.cell(x, y)
            var best = (square: TrailHeights.reach * TrailHeights.reach, height: Float.nan)
            for column in middle.x - 1...middle.x + 1 {
                for row in middle.y - 1...middle.y + 1 {
                    for index in cells[Cell(x: column, y: row)] ?? [] {
                        let piece = pieces[Int(index)]
                        let square = piece.dx * piece.dx + piece.dy * piece.dy
                        let t =
                            square > 0
                            ? min(max(((x - piece.x) * piece.dx + (y - piece.y) * piece.dy) / square, 0), 1) : 0
                        let (east, north) = (piece.x + t * piece.dx - x, piece.y + t * piece.dy - y)
                        let away = east * east + north * north
                        let height = piece.from + Float(t) * (piece.to - piece.from)
                        if away < best.square - 0.01 || away < best.square + 0.01 && best.height.isNaN {
                            best = (away, height)
                        }
                    }
                }
            }
            return best.height.isNaN ? nil : best.height
        }
    }
}

/// Two are the same when the data has the same for them. A hike is also compared by its lines.
extension TrailHeights: Hashable {
    public static func == (a: Self, b: Self) -> Bool { a.parts.map(\.text) == b.parts.map(\.text) }
    public func hash(into hasher: inout Hasher) { for part in parts { hasher.combine(part.text) } }
}

// MARK: Trails without one walk

/// What can be said about the heights of a trail system where no walk is given: never how much a hike there climbs.
public struct Relief: Sendable, Hashable {
    /// Estimated, m above sea level.
    public var lowest: Double
    public var highest: Double
    /// Where those are, on a trail.
    public var lowestPlace: Coordinate
    public var highestPlace: Coordinate
    /// How steep the trails are on average, up or down, as height for each metre walked. 0.05 is 5 %.
    public var averageGrade: Double
    /// How much of the trails is steeper than 10 %, from 0 to 1.
    public var steepShare: Double

    /// How hilly the trails are, all of them together. A single one can be much steeper.
    public enum Hilliness: Sendable, CaseIterable { case flat, gentle, hilly, steep }

    /// By the average grade. Our own words for it, as there is no standard: near Lake Erie it is under 1 %, in the hills
    /// northwest of Detroit 3 to 5 %, in the Porcupine Mountains 6 to 7 %, and on the steepest dunes and ridges about 9 %.
    public var hilliness: Hilliness { Self.hilliness(of: averageGrade) }

    static func hilliness(of grade: Double) -> Hilliness {
        switch grade {
        case ..<0.015: .flat
        case ..<0.035: .gentle
        case ..<0.08: .hilly
        default: .steep
        }
    }
}

extension TrailHeights {
    /// Steepness is taken over about this far, m: less would be the noise of the model.
    private static let slope = 60.0
    private static let steep = 0.1
    /// What the data rounds heights to, m.
    private static let unit = 0.5

    /// Nil when the heights of any line are not known, as the highest place could be there, and when all trails together are
    /// too short to say how steep they are.
    var relief: Relief? {
        var (low, high) = (
            (height: Float.infinity, place: Coordinate?.none), (height: -Float.infinity, place: Coordinate?.none)
        )
        var (length, rise, steep) = (0.0, 0.0, 0.0)
        for part in parts {
            guard let all = part.heights else { return nil }
            for (line, heights) in zip(part.lines, all) {
                guard let heights else { return nil }
                let edge = TrailGraph.Edge(line)
                let step = edge.length / Double(heights.count - 1)
                for (index, height) in heights.enumerated() {
                    if height < low.height { low = (height, edge.point(at: Double(index) * step)) }
                    if height > high.height { high = (height, edge.point(at: Double(index) * step)) }
                }
                // Rounded to half a metre, the heights of a very short line would make it look steep.
                let isShort = edge.length < Self.slope / 2
                let pieces = max(Int((edge.length / Self.slope).rounded()), 1)
                for piece in 0..<pieces {
                    let (from, to) = (
                        piece * (heights.count - 1) / pieces, (piece + 1) * (heights.count - 1) / pieces
                    )
                    let along = Double(to - from) * step
                    let up = max(Double(abs(heights[to] - heights[from])) - (isShort ? Self.unit : 0), 0)
                    (length, rise) = (length + along, rise + up)
                    if up > Self.steep * along { steep += along }
                }
            }
        }
        guard let lowest = low.place, let highest = high.place, length >= Self.slope / 2 else { return nil }
        return Relief(
            lowest: Double(low.height), highest: Double(high.height), lowestPlace: lowest, highestPlace: highest,
            averageGrade: rise / length, steepShare: steep / length)
    }
}
