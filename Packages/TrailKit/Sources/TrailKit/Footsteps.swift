import Foundation

/// The way a hiker has walked, to lead them back along it where there is no trail to follow. Where they have come by an
/// earlier part of it, the way back leaves out what they walked in between.
struct Footsteps: Sendable {
    /// Two places this close, m, are on the same way: GPS can't tell them apart.
    private static let same = TrailGraph.snap
    /// Over a longer gap, m, nobody knows how the hiker got from one side to the other: there can be a lake or a drive in it.
    private static let bridge = 200.0

    private struct Step {
        var place: Coordinate
        /// Where in the path it is.
        var piece: Int
        var index: Int
        /// Along the way back, m, and the step that comes next on it. Nil when no way back is known from here.
        var toStart: Double?
        var next: Int?
    }

    private struct Cell: Hashable {
        var north: Int
        var east: Int
    }

    private var steps: [Step] = []
    /// The steps in each square of `same`, in the order in which they came.
    private var cells: [Cell: [Int]] = [:]

    /// What no way back may lead over.
    struct Limits {
        /// The pieces of the path that begin after a drive. Nobody walks the way of a car, however short it was.
        var afterDrives: Set<Int> = []
        /// Whether a place is on a part that is listed as closed, and whether the way from one place to the next leads over one.
        var isShut: (Coordinate) -> Bool = { _ in false }
        var isCutOff: (Coordinate, Coordinate) -> Bool = { _, _ in false }
    }

    /// Takes over what is new in `path`. What isn't there any more, such as a drive, goes.
    mutating func follow(_ path: [[Coordinate]], limits: Limits = Limits()) {
        while let last = steps.last, !Self.has(path, last) {
            cells[cell(of: last.place)]?.removeLast()
            steps.removeLast()
        }
        var (piece, index) = steps.last.map { ($0.piece, $0.index + 1) } ?? (0, 0)
        while piece < path.count {
            while index < path[piece].count {
                add(path[piece][index], piece, index, limits)
                index += 1
            }
            (piece, index) = (piece + 1, 0)
        }
    }

    private static func has(_ path: [[Coordinate]], _ step: Step) -> Bool {
        step.piece < path.count && step.index < path[step.piece].count && path[step.piece][step.index] == step.place
    }

    private mutating func add(_ place: Coordinate, _ piece: Int, _ index: Int, _ limits: Limits) {
        var step = Step(place: place, piece: piece, index: index)
        if steps.isEmpty {
            step.toStart = 0
        } else if !limits.isShut(place) {
            func look(at other: Int, within limit: Double) {
                guard let toStart = steps[other].toStart else { return }
                let distance = place.distance(to: steps[other].place)
                if distance <= limit, toStart + distance < step.toStart ?? .infinity,
                    !limits.isCutOff(place, steps[other].place)
                {
                    (step.toStart, step.next) = (toStart + distance, other)
                }
            }
            let before = steps[steps.count - 1].piece
            if before == piece {
                look(at: steps.count - 1, within: .infinity)
            } else if !(before + 1...piece).contains(where: limits.afterDrives.contains) {
                look(at: steps.count - 1, within: Self.bridge)
            }
            let here = cell(of: place)
            for north in -1...1 {
                for east in -1...1 {
                    for other in cells[Cell(north: here.north + north, east: here.east + east)] ?? [] {
                        look(at: other, within: Self.same)
                    }
                }
            }
        }
        steps.append(step)
        cells[cell(of: place), default: []].append(steps.count - 1)
    }

    /// All squares are as wide as those where the hike began, which is near enough for a hike.
    private func cell(of place: Coordinate) -> Cell {
        let degree = 111_195.0
        let east = degree * cos((steps.first?.place.latitude ?? place.latitude) * .pi / 180)
        return Cell(
            north: Int((place.latitude * degree / Self.same).rounded(.down)),
            east: Int((place.longitude * east / Self.same).rounded(.down)))
    }

    /// Where the hike began, and the last place on the path.
    var start: Coordinate? { steps.first?.place }
    var last: Coordinate? { steps.last?.place }

    /// Back to the start from `place`, which is where the hiker is now. Nil when a part of the way is missing.
    func wayBack(from place: Coordinate) -> TrailGraph.Way? {
        guard let last = steps.last, let toStart = last.toStart else { return nil }
        var line = [place]
        var next: Int? = steps.count - 1
        while let step = next {
            line.append(steps[step].place)
            next = steps[step].next
        }
        return TrailGraph.Way(length: toStart + place.distance(to: last.place), line: line)
    }
}
