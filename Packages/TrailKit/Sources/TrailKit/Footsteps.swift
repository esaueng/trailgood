import Foundation

/// The way a hiker has walked, to lead them back along it where there is no trail to follow. Where they have come by an
/// earlier part of it, the way back leaves out what they walked in between.
///
/// Close to a closed part GPS is too rough to say whether the hiker was on it, or on an open trail that crosses it, runs next to
/// it or goes round it. So there the way back follows the open trails on the map that the hiker can have been on, and ends
/// where they do.
struct Footsteps: Sendable {
    /// Two places this close, m, are on the same way: GPS can't tell them apart.
    private static let same = TrailGraph.snap
    /// Further than this, m, from the straight line between two steps an open trail is another way than the hiker's.
    private static let astray = 10.0
    /// Over a longer gap, m, nobody knows how the hiker got from one side to the other: there can be a lake or a drive in it.
    private static let bridge = 200.0

    private struct Step {
        var place: Coordinate
        /// Where in the path it is.
        var piece: Int
        var index: Int
        /// Where the hiker can have been then. Empty when no way back is known from here.
        var spots: [Spot] = []
    }

    /// The place itself, or one on an open trail next to it.
    private struct Spot {
        var trail: TrailGraph.Position?
        /// Along the way back, m, and the spot that comes next on it.
        var toStart: Double
        var next: (step: Int, spot: Int)?
        /// The open trail that leads there. Empty when it is a straight line.
        var way: [Coordinate] = []
    }

    private struct Cell: Hashable {
        var north: Int
        var east: Int
    }

    /// What there is to know about the land and the hike besides the path.
    struct Setting {
        var trails = TrailGraph(lines: [])
        /// Somebody this close to a closed part, m, is on it when no open trail is close to them.
        var width = 25.0
        /// The pieces of the path that begin after a drive. Nobody walks the way of a car, however short it was, and however
        /// close to an earlier place it ended: that can be on the other side of a river.
        var afterDrives: Set<Int> = []
    }

    private var steps: [Step] = []
    /// The steps in each square of `same`, in the order in which they came.
    private var cells: [Cell: [Int]] = [:]

    /// Takes over what is new in `path`. What isn't there any more, such as a drive, goes.
    mutating func follow(_ path: [[Coordinate]], in setting: Setting = Setting()) {
        while let last = steps.last, !Self.has(path, last) {
            cells[cell(of: last.place)]?.removeLast()
            steps.removeLast()
        }
        var (piece, index) = steps.last.map { ($0.piece, $0.index + 1) } ?? (0, 0)
        while piece < path.count {
            while index < path[piece].count {
                add(path[piece][index], piece, index, in: setting)
                index += 1
            }
            (piece, index) = (piece + 1, 0)
        }
    }

    private static func has(_ path: [[Coordinate]], _ step: Step) -> Bool {
        step.piece < path.count && step.index < path[step.piece].count && path[step.piece][step.index] == step.place
    }

    private mutating func add(_ place: Coordinate, _ piece: Int, _ index: Int, in setting: Setting) {
        var step = Step(place: place, piece: piece, index: index)
        if let last = steps.last {
            var others: [Int] = []
            // Where they were just before, unless nobody knows how they came from there.
            if last.piece == piece || place.distance(to: last.place) <= Self.bridge { others.append(steps.count - 1) }
            let here = cell(of: place)
            for north in -1...1 {
                for east in -1...1 {
                    others += (cells[Cell(north: here.north + north, east: here.east + east)] ?? []).filter {
                        $0 != others.first && place.distance(to: steps[$0].place) <= Self.same
                    }
                }
            }
            let isAfterDrive = setting.afterDrives.contains { $0 <= piece }
            if !isAfterDrive { step.spots = spots(at: place, from: others, in: setting) }
        } else {
            let trails = setting.trails
            let near = trails.isNearClosed(place, place) ? trails.openPlaces(near: place) : []
            step.spots = near.isEmpty ? [Spot(toStart: 0)] : near.map { Spot(trail: $0, toStart: 0) }
        }
        steps.append(step)
        cells[cell(of: place), default: []].append(steps.count - 1)
    }

    /// Where the hiker can be at `place`, each with the shortest way back by one of the steps `others`.
    private func spots(at place: Coordinate, from others: [Int], in setting: Setting) -> [Spot] {
        let trails = setting.trails
        guard !trails.isShut(at: place, within: setting.width) else { return [] }
        var straight: Spot?
        var onTrails: [Spot] = []
        var near: [TrailGraph.Position]?
        for other in others where !steps[other].spots.isEmpty {
            let from = steps[other]
            guard trails.isNearClosed(place, from.place) else {
                for (index, spot) in from.spots.enumerated() {
                    let toStart = spot.toStart + place.distance(to: spot.trail?.coordinate ?? from.place)
                    if toStart < straight?.toStart ?? .infinity {
                        straight = Spot(toStart: toStart, next: (other, index))
                    }
                }
                continue
            }
            let here = near ?? trails.openPlaces(near: place)
            near = here
            let (line, limit) = (TrailGraph.Edge([place, from.place]), 3 * place.distance(to: from.place) + 50)
            for (index, spot) in from.spots.enumerated() {
                for end in spot.trail.map({ [$0] }) ?? trails.openPlaces(near: from.place) {
                    for begin in here {
                        // A way that leads somewhere else is not the one they came.
                        guard let way = trails.openWay(from: begin, to: end, within: limit),
                            way.line.allSatisfy({ line.nearest(to: $0, within: Self.astray) != nil })
                        else { continue }
                        let new = Spot(
                            trail: begin, toStart: spot.toStart + way.length, next: (other, index), way: way.line)
                        if let same = onTrails.firstIndex(where: { $0.trail?.edge == begin.edge }) {
                            if new.toStart < onTrails[same].toStart { onTrails[same] = new }
                        } else {
                            onTrails.append(new)
                        }
                    }
                }
            }
        }
        return [straight].compactMap(\.self) + onTrails
    }

    /// All squares are as wide as those where the hike began, which is near enough for a hike.
    private func cell(of place: Coordinate) -> Cell {
        let degree = 111_195.0
        let east = degree * cos((steps.first?.place.latitude ?? place.latitude) * .pi / 180)
        return Cell(
            north: Int((place.latitude * degree / Self.same).rounded(.down)),
            east: Int((place.longitude * east / Self.same).rounded(.down)))
    }

    /// Where the hike began.
    var start: Coordinate? { steps.first?.place }

    /// Back to the start from `place`, which is where the hiker is now. Nil when a part of the way is missing.
    func wayBack(from place: Coordinate, in setting: Setting = Setting()) -> TrailGraph.Way? {
        guard !steps.isEmpty,
            // The nearest trail with a way back, so that nobody on one side of a closed bridge is taken for being on the other.
            let here = spots(at: place, from: [steps.count - 1], in: setting).min(by: {
                ($0.trail?.distance ?? 0, $0.toStart) < ($1.trail?.distance ?? 0, $1.toStart)
            })
        else { return nil }
        // Next to a closed part it begins on the open trail there, and not where GPS says, which can be on the closed one.
        var line = [here.trail?.coordinate ?? place]
        func add(_ place: Coordinate) { if line.last != place { line.append(place) } }
        var spot = here
        while let next = spot.next {
            spot.way.forEach(add)
            spot = steps[next.step].spots[next.spot]
            add(spot.trail?.coordinate ?? steps[next.step].place)
        }
        return TrailGraph.Way(length: here.toStart, line: line)
    }
}
