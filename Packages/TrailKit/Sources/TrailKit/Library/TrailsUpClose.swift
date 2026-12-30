import Foundation
import Synchronization

/// The exact lines of all trails, for a map that is so close that the outlines of `Edition.hikes` would lie beside them. All
/// of them take far too much memory, so it reads one square of the map after the other, and only the trails in it.
public final class TrailsUpClose: Sendable {
    /// The zoom level whose tiles are the squares, about 14 km wide in Michigan. A phone shows two to six of them where the
    /// lines begin to matter, and one or two from closer up.
    public static let level = 11
    /// How many squares stay in memory: those on the screen, and those a finger has just left.
    private static let kept = 12

    private struct Square: Hashable { var x, y: Int }
    private struct Part {
        var line: TrailLine
        var bounds: Bounds
    }

    private let hikes: [Hike]
    private let files: [Region.ID: AppFile]
    private let store: LibraryStore
    /// One reads at a time: the next one mostly wants the same square. The last one used is at the end.
    private let squares = Mutex<[(square: Square, parts: [Part])]>([])
    private let boxes = Mutex<[Bounds]?>(nil)

    init(_ hikes: [Hike], files: [Region.ID: AppFile], in store: LibraryStore) {
        (self.hikes, self.files, self.store) = (hikes, files, store)
    }

    /// What of the trails is in a tile of the map and just around it, each path once. Reads from the disk, so never on the
    /// main thread.
    ///
    /// - Parameter zoom: `level` or closer.
    public func lines(inTile x: Int, _ y: Int, zoom: Int) -> [TrailLine] {
        let shift = zoom - Self.level
        guard shift >= 0 else { return [] }
        // As much around it as MapLibre keeps, so that nothing ends at its edge.
        let area = Bounds(x: x, y: y, zoom: zoom, margin: 0.25)
        return parts(of: Square(x: x >> shift, y: y >> shift)).flatMap { part -> [TrailLine] in
            guard part.bounds.meets(area, margin: 0) else { return [] }
            return part.line.pieces(in: area)
        }
    }

    /// The trails with a line in an area for which `isSeen` says so of its points, by their exact lines.
    public func trails(
        from sw: Coordinate, to ne: Coordinate, where isSeen: ([Coordinate]) -> Bool
    ) -> Set<Hike.ID> {
        let area = Bounds([sw, ne])
        let (first, last) = (Self.square(sw), Self.square(ne))
        var found: Set<Hike.ID> = []
        for x in first.x...max(last.x, first.x) {
            for y in last.y...max(first.y, last.y) {
                for part in parts(of: Square(x: x, y: y))
                where part.bounds.meets(area, margin: 0) && !found.isSuperset(of: part.line.trails) {
                    if isSeen(part.line.points) { found.formUnion(part.line.trails) }
                }
            }
        }
        return found
    }

    /// The trails whose outline can come by in an area, without looking closer. In the order of the edition.
    public func outlines(from sw: Coordinate, to ne: Coordinate) -> [Hike] {
        near(Bounds([sw, ne]), margin: Edition.outlineMargin)
    }

    private func near(_ area: Bounds, margin: Double) -> [Hike] {
        let boxes = boxes.withLock { known in
            if let known { return known }
            let new = hikes.map { Bounds($0.lines.lazy.joined()) }
            known = new
            return new
        }
        return zip(hikes, boxes).compactMap { hike, box in box.meets(area, margin: margin) ? hike : nil }
    }

    private static func square(_ place: Coordinate) -> Square {
        let size = exp2(Double(level))
        let sine = sin(place.latitude * .pi / 180)
        return Square(
            x: Int((place.longitude / 360 + 0.5) * size),
            y: Int((0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi)) * size))
    }

    private func parts(of square: Square) -> [Part] {
        squares.withLock { squares in
            if let index = squares.firstIndex(where: { $0.square == square }) {
                squares.append(squares.remove(at: index))
                return squares[squares.count - 1].parts
            }
            let (parts, isWhole) = read(square)
            // What can't be read now may be there the next time.
            guard isWhole else { return parts }
            squares.append((square, parts))
            if squares.count > Self.kept { squares.removeFirst() }
            return parts
        }
    }

    private func read(_ square: Square) -> (parts: [Part], isWhole: Bool) {
        let area = Bounds(x: square.x, y: square.y, zoom: Self.level, margin: 0.25)
        var (near, isWhole) = (near(area, margin: Edition.outlineMargin), true)
        // A box around a trail says little of a long one.
        near.removeAll { hike in
            !hike.lines.contains { line in Bounds(line).meets(area, margin: Edition.outlineMargin) }
        }
        for (region, some) in Dictionary(grouping: near.indices, by: { near[$0].region ?? "" }) {
            let full = files[region].flatMap { file in
                autoreleasepool {
                    (try? store.read(file)).map { data in
                        let hikes = RegionTrails.hikes(Set(some.map { near[$0].id }), in: data)
                        return Dictionary(hikes.map { ($0.id, $0.lines) }) { first, _ in first }
                    }
                }
            }
            for index in some {
                // Better 10 m beside it than none.
                if let lines = full?[near[index].id] { near[index].lines = lines } else { isWhole = false }
            }
        }
        return (TrailLine.once(near, in: area).map { Part(line: $0, bounds: $0.bounds) }, isWhole)
    }
}

extension TrailLine {
    /// Only what comes by in an area. A long trail would else be handed over whole for every tile it touches.
    fileprivate func pieces(in area: Bounds) -> [TrailLine] {
        var pieces: [TrailLine] = []
        var isIn = false
        for (from, to) in zip(points, points.dropFirst()) {
            guard area.isMet(from, to) else {
                isIn = false
                continue
            }
            if isIn { pieces[pieces.count - 1].points.append(to) } else {
                var piece = self
                piece.points = [from, to]
                pieces.append(piece)
                isIn = true
            }
        }
        return pieces
    }
}

extension Bounds {
    /// A tile of the map, and `margin` of its width more on each side.
    fileprivate init(x: Int, y: Int, zoom: Int, margin: Double) {
        let size = exp2(Double(zoom))
        func latitude(_ y: Double) -> Double { atan(sinh(.pi * (1 - 2 * y / size))) * 180 / .pi }
        self.init([])
        (west, east) = ((Double(x) - margin) / size * 360 - 180, (Double(x) + 1 + margin) / size * 360 - 180)
        (north, south) = (latitude(Double(y) - margin), latitude(Double(y) + 1 + margin))
    }
}
