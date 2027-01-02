import Foundation

// What makes joining the trails of a whole region quick. Both only leave out what can't matter, so the result is the same
// as without them, to the last digit: saved hikes are replayed over these trails.

/// Which of many areas are near a place, without looking at all of them.
struct AreaIndex {
    private struct Cell: Hashable { var x, y: Int32 }
    /// About 1,100 m high, and 800 m wide in Michigan.
    private static let size = 0.01
    /// More than any two trails can be apart and still have to do with each other, m.
    private static let margin = 40.0
    private var cells: [Cell: [Int32]] = [:]

    init(_ areas: some Sequence<Bounds>) {
        for (index, area) in areas.enumerated() {
            for cell in Self.cells(area, margin: 0) { cells[cell, default: []].append(Int32(index)) }
        }
    }

    /// All that can be within `margin` of `area`, m, and some that are not, in order.
    func near(_ area: Bounds, margin: Double = Self.margin) -> [Int] {
        var found: [Int32] = []
        // Also to the side, where a degree is less wide.
        for cell in Self.cells(area, margin: margin * 0.000015) { found += cells[cell] ?? [] }
        found.sort()
        var last: Int32 = -1
        return found.compactMap { index in
            defer { last = index }
            return index == last ? nil : Int(index)
        }
    }

    private static func cells(_ area: Bounds, margin: Double) -> [Cell] {
        guard area.south <= area.north, area.west <= area.east else { return [] }
        func cell(_ degrees: Double) -> Int32 { Int32((degrees / size).rounded(.down)) }
        let rows = cell(area.south - margin)...cell(area.north + margin)
        return (cell(area.west - margin)...cell(area.east + margin)).flatMap { x in rows.map { Cell(x: x, y: $0) } }
    }
}

/// The areas of a long line's parts, to look only at the parts that can be the nearest to a place.
struct LineParts: Sendable {
    /// Segments in each part.
    private static let size = 16
    private var areas: [Bounds] = []

    /// None for a short line, where looking at all of it is quicker.
    init(_ points: [Coordinate]) {
        guard points.count > 2 * Self.size else { return }
        areas = stride(from: 0, to: points.count - 1, by: Self.size).map {
            Bounds(points[$0...min($0 + Self.size, points.count - 1)])
        }
    }

    var isEmpty: Bool { areas.isEmpty }
    var indices: Range<Int> { areas.indices }

    /// The segments of a part. Segment `i` goes from point `i - 1` to point `i`.
    func segments(_ part: Int, of count: Int) -> Range<Int> {
        part * Self.size + 1..<min((part + 1) * Self.size + 1, count)
    }

    /// No place of the part is nearer to `place` than this, m², on the same flat map as in `Edge.nearest`.
    func least(_ part: Int, to place: Coordinate, east: Double, metres: Double) -> Double {
        let area = areas[part]
        let x = max(0, (area.west - place.longitude) * east, (place.longitude - area.east) * east)
        let y = max(0, (area.south - place.latitude) * metres, (place.latitude - area.north) * metres)
        return x * x + y * y
    }
}

/// The land along a long line: at least as far to each side as a square is wide, and up to twice that.
struct Corridor: Sendable {
    private struct Cell: Hashable { var x, y: Int32 }
    /// Degrees.
    private let size: Double
    private var cells: Set<Cell> = []

    /// - Parameter size: Of a square, degrees: 0.04 is 4.4 km high, and 3 km wide in the north of Michigan.
    init(_ lines: [Coordinate]..., size: Double = 0.04) { self.init(lines, size: size) }

    init(_ lines: [[Coordinate]], size: Double) {
        self.size = size
        for cell in lines.reduce(into: Set<Cell>(), { $0.formUnion(cells(along: $1)) }) {
            for x in cell.x - 1...cell.x + 1 { for y in cell.y - 1...cell.y + 1 { cells.insert(Cell(x: x, y: y)) } }
        }
    }

    func meets(_ line: [Coordinate]) -> Bool { cells(along: line).contains(where: cells.contains) }

    private func cells(along line: [Coordinate]) -> Set<Cell> {
        func cell(_ place: Coordinate) -> Cell {
            Cell(
                x: Int32((place.longitude / size).rounded(.down)), y: Int32((place.latitude / size).rounded(.down)))
        }
        var cells = Set(line.map(cell))
        for (a, b) in zip(line, line.dropFirst()) where cell(a) != cell(b) {
            let steps = Int(max(abs(a.latitude - b.latitude), abs(a.longitude - b.longitude)) / size * 4) + 1
            for step in 1..<max(steps, 2) {
                let share = Double(step) / Double(steps)
                cells.insert(
                    cell(
                        Coordinate(
                            latitude: a.latitude + share * (b.latitude - a.latitude),
                            longitude: a.longitude + share * (b.longitude - a.longitude))))
            }
        }
        return cells
    }
}
