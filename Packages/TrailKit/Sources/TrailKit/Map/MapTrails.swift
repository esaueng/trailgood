import Foundation

/// Trails as lines on the flat map of the world, in as little memory as they fit: a watch has all of the state's at once.
public struct MapTrails: Sendable {
    /// What the data says of a line, the most careful of what it could be. No line says that a trail is open.
    public enum Look: UInt8, Sendable, CaseIterable {
        case noneListed, mayBePrivate
        /// A part of a trail on it is closed, and the data can't say which.
        case somewhereClosed
        case closed
    }

    /// All that goes on without a gap and looks the same, whichever trails it is of: so the dashes go on too.
    public struct Line: Sendable {
        public let look: Look
        /// All of it is of trails so short that from farther out the gaps between the dashes would hide them.
        public let isShort: Bool
        /// In `pieces`.
        public let pieces: Range<Int32>
    }

    /// A line is in short pieces, so that only what is in sight is drawn. Each ends with the point where the next one begins.
    public struct Piece: Sendable {
        /// In `points`.
        public let points: Range<Int32>
        public let least: SIMD2<Int32>
        public let most: SIMD2<Int32>
        /// How far from the beginning of its line it begins, in units.
        public let start: Double
        /// In `owners`. Pieces of the same trails can have the same.
        let owners: Range<Int32>
    }

    /// So many units are the width of the world. One is 13 mm in Michigan.
    public static let world = 2_147_483_648.0
    /// Steps from one point to the next in a piece.
    private static let steps = 48

    public private(set) var lines: [Line] = []
    public private(set) var pieces: [Piece] = []
    public private(set) var points: [SIMD2<Int32>] = []
    /// The trails on each line, by where they are in the list of the edition.
    private var owners: [Int32] = []

    public init() {}

    /// - Parameters:
    ///   - places: Where each trail is in the list of the edition. One that isn't there is left out.
    ///   - step: Points closer to the last one than this are left out, m, and so are lines much shorter than it.
    init(_ all: [TrailLine], places: [Hike.ID: Int], step: Double = 0) {
        var ends = Ends(all)
        var known: [[Int32]: Range<Int32>] = [:]
        for index in all.indices where !ends.isUsed[index] {
            let chain = ends.chain(from: index)
            // The trails of each part of it, and its points.
            var parts: [(owners: [Int32], points: [SIMD2<Int32>])] = []
            var isShort = true
            for (index, isTurned) in chain {
                let own = all[index].trails.compactMap { places[$0] }.map { Int32($0) }
                guard !own.isEmpty else {
                    // The rest of the chain is another line.
                    add(parts, Look(all[index]), isShort: isShort, step: step, &known)
                    (parts, isShort) = ([], true)
                    continue
                }
                isShort = isShort && all[index].isShort
                let points = all[index].points.map { Self.point(WorldPoint($0)) }
                if parts.last?.owners != own { parts.append((own, [])) }
                parts[parts.count - 1].points += isTurned ? points.reversed() : points
            }
            add(parts, Look(all[index]), isShort: isShort, step: step, &known)
        }
        // They grow by doubling, and stay in memory.
        (points, pieces, lines, owners) = (Array(points), Array(pieces), Array(lines), Array(owners))
    }

    private mutating func add(
        _ parts: [(owners: [Int32], points: [SIMD2<Int32>])], _ look: Look, isShort: Bool, step: Double,
        _ known: inout [[Int32]: Range<Int32>]
    ) {
        guard let first = parts.first?.points.first else { return }
        let latitude = atan(sinh(.pi * (1 - 2 * Double(first.y) / Self.world)))
        let least = step / (Self.earth * cos(latitude)) * Self.world
        let (firstPoint, firstPiece) = (points.count, pieces.count)
        var (start, last, whole) = (0.0, first, 0.0)
        for (number, part) in parts.enumerated() {
            var row = [last]
            for (index, point) in part.points.enumerated() where point != last {
                let isLast = number == parts.count - 1 && index == part.points.count - 1
                let far = Self.distance(last, point)
                guard far >= least || isLast else { continue }
                row.append(point)
                whole += far
                last = point
            }
            guard row.count >= 2 else { continue }
            let own =
                known[part.owners] ?? Int32(owners.count)..<Int32(owners.count + part.owners.count)
            if known[part.owners] == nil {
                known[part.owners] = own
                owners += part.owners
            }
            for from in stride(from: 0, to: row.count - 1, by: Self.steps) {
                let some = row[from...min(from + Self.steps, row.count - 1)]
                var (low, high, length) = (some[from], some[from], 0.0)
                for i in from + 1...some.endIndex - 1 {
                    (low, high) = (pointwiseMin(low, row[i]), pointwiseMax(high, row[i]))
                    length += Self.distance(row[i - 1], row[i])
                }
                pieces.append(
                    Piece(
                        points: Int32(points.count)..<Int32(points.count + some.count), least: low, most: high,
                        start: start, owners: own))
                points += some
                start += length
            }
        }
        // A line that is much shorter than the step between two points can't be seen on such a map.
        guard pieces.count > firstPiece, whole >= least / 4 else {
            points.removeLast(points.count - firstPoint)
            pieces.removeLast(pieces.count - firstPiece)
            return
        }
        lines.append(Line(look: look, isShort: isShort, pieces: Int32(firstPiece)..<Int32(pieces.count)))
    }

    /// Every line of these trails, also where it runs on that of another one.
    init(_ hikes: [Hike], places: [Hike.ID: Int]) {
        var known: [[Int32]: Range<Int32>] = [:]
        for hike in hikes {
            guard let place = places[hike.id] else { continue }
            for line in hike.lines {
                let points = line.map { Self.point(WorldPoint($0)) }
                add([([Int32(place)], points)], .noneListed, isShort: false, step: 0, &known)
            }
        }
    }

    /// Finds the line that goes on where another one ends.
    private struct Ends {
        private struct Key: Hashable {
            var point: SIMD2<Int32>
            var look: Look
        }
        private let ends: [(first: SIMD2<Int32>, last: SIMD2<Int32>, look: Look)]
        private var at: [Key: [Int]] = [:]
        private(set) var isUsed: [Bool]

        init(_ lines: [TrailLine]) {
            ends = lines.map { line in
                let (first, last) = (line.points.first, line.points.last)
                return (
                    first.map { MapTrails.point(WorldPoint($0)) } ?? .zero,
                    last.map { MapTrails.point(WorldPoint($0)) } ?? .zero, Look(line)
                )
            }
            isUsed = lines.map(\.points.isEmpty)
            for (index, line) in ends.enumerated() where !isUsed[index] {
                at[Key(point: line.first, look: line.look), default: []].append(index)
                at[Key(point: line.last, look: line.look), default: []].append(index)
            }
        }

        /// A line with all that goes on from its two ends, in order, and which of them are the other way round.
        mutating func chain(from index: Int) -> [(index: Int, isTurned: Bool)] {
            isUsed[index] = true
            let look = ends[index].look
            func follow(_ start: SIMD2<Int32>, _ isUsed: inout [Bool]) -> [(index: Int, isTurned: Bool)] {
                var (found, point) = ([(index: Int, isTurned: Bool)](), start)
                while let next = at[Key(point: point, look: look)]?.first(where: { !isUsed[$0] }) {
                    isUsed[next] = true
                    let isTurned = ends[next].first != point
                    found.append((next, isTurned))
                    point = isTurned ? ends[next].first : ends[next].last
                }
                return found
            }
            let after = follow(ends[index].last, &isUsed)
            let before = follow(ends[index].first, &isUsed)
            // Those before are found from the middle outward, and walked toward it.
            return before.reversed().map { ($0.index, !$0.isTurned) } + [(index, false)] + after
        }
    }

    /// Bytes, roughly.
    public var bytes: Int {
        points.count * MemoryLayout<SIMD2<Int32>>.stride + pieces.count * MemoryLayout<Piece>.stride
            + lines.count * MemoryLayout<Line>.stride + owners.count * 4
    }

    /// Around the equator, m, on the ball that such maps are of.
    public static let earth = 40_075_016.7

    public static func point(_ place: WorldPoint) -> SIMD2<Int32> {
        func unit(_ share: Double) -> Int32 {
            Int32(min(max((share.isFinite ? share : 0) * world, 0), world - 1))
        }
        return SIMD2(unit(place.x), unit(place.y))
    }

    private static func distance(_ a: SIMD2<Int32>, _ b: SIMD2<Int32>) -> Double {
        hypot(Double(b.x) - Double(a.x), Double(b.y) - Double(a.y))
    }

    /// The trails on a piece, by where they are in the list of the edition.
    public func trails(of piece: Piece) -> ArraySlice<Int32> {
        owners[Int(piece.owners.lowerBound)..<Int(piece.owners.upperBound)]
    }

    // MARK: What is where

    /// The trails that come by a place, and how far from it, as a share of the world. The nearest first.
    public func trails(by place: WorldPoint, within reach: Double) -> [(trail: Int, distance: Double)] {
        let (x, y) = (place.x * Self.world, place.y * Self.world)
        let reach = reach * Self.world
        var found: [Int32: Double] = [:]
        for piece in pieces
        where Double(piece.least.x) - reach <= x && Double(piece.most.x) + reach >= x
            && Double(piece.least.y) - reach <= y && Double(piece.most.y) + reach >= y
        {
            var best = Double.infinity
            for i in Int(piece.points.lowerBound)..<Int(piece.points.upperBound) - 1 {
                let (a, b) = (points[i], points[i + 1])
                let (dx, dy) = (Double(b.x) - Double(a.x), Double(b.y) - Double(a.y))
                let (px, py) = (x - Double(a.x), y - Double(a.y))
                let share = min(max((px * dx + py * dy) / max(dx * dx + dy * dy, 1), 0), 1)
                best = min(best, hypot(px - share * dx, py - share * dy))
            }
            guard best <= reach else { continue }
            for trail in trails(of: piece) { found[trail] = min(found[trail] ?? .infinity, best) }
        }
        return found.map { (Int($0.key), $0.value / Self.world) }.sorted {
            ($0.distance, $0.trail) < ($1.distance, $1.trail)
        }
    }

    /// The trails with a line in an area. For each how much of it is there, in widths of the world, and a place on it that is
    /// about halfway along what is there.
    public func trails(from least: WorldPoint, to most: WorldPoint) -> [Int: (length: Double, place: WorldPoint)] {
        let (low, high) = (Self.point(least), Self.point(most))
        func isIn(_ point: SIMD2<Int32>) -> Bool {
            point.x >= low.x && point.x <= high.x && point.y >= low.y && point.y <= high.y
        }
        var steps: [Int32: [(length: Double, place: SIMD2<Int32>)]] = [:]
        for piece in pieces
        where piece.least.x <= high.x && piece.most.x >= low.x && piece.least.y <= high.y && piece.most.y >= low.y {
            var (length, last) = (0.0, SIMD2<Int32>?.none)
            for point in points[Int(piece.points.lowerBound)..<Int(piece.points.upperBound)] where isIn(point) {
                if let last { length += Self.distance(last, point) }
                last = point
            }
            guard last != nil else { continue }
            let inside = points[Int(piece.points.lowerBound)..<Int(piece.points.upperBound)].filter(isIn)
            for trail in trails(of: piece) { steps[trail, default: []].append((length, inside[inside.count / 2])) }
        }
        return Dictionary(
            uniqueKeysWithValues: steps.map { trail, steps in
                let whole = steps.reduce(0) { $0 + $1.length }
                var (left, place) = (whole / 2, steps[0].place)
                for step in steps {
                    place = step.place
                    if left <= step.length { break }
                    left -= step.length
                }
                let world = WorldPoint(x: Double(place.x) / Self.world, y: Double(place.y) / Self.world)
                return (Int(trail), (whole / Self.world, world))
            })
    }
}

extension MapTrails.Look {
    init(_ line: TrailLine) {
        // A closure says more than that it may be private.
        self =
            switch line.closure {
            case .closed: .closed
            case .somewhere: .somewhereClosed
            case .noneListed: line.mayBePrivate ? .mayBePrivate : .noneListed
            }
    }
}

/// The trails of an edition for a map that shows all of them. The outlines of all of them stay in memory. Of the exact lines,
/// which a map from close up needs, only those around what is shown do.
public actor TrailsOnMap {
    /// All trails by their outlines, for a map from far away, from less far, and from as close as they can be used. On the
    /// first two no parts of a trail can be told, so one with something closed is that as a whole.
    public struct Outlines: Sendable {
        /// 700 m from point to point, without the shortest trails.
        public fileprivate(set) var far = MapTrails()
        /// 130 m from point to point.
        public fileprivate(set) var middle = MapTrails()
        /// As they are, up to 10 m beside their trail.
        public fileprivate(set) var near = MapTrails()
    }

    /// The zoom of the squares that the exact lines are read by. About 14 km wide in Michigan.
    public static let level = 11
    /// How many stay in memory. A watch shows four at most.
    private static let kept = 6
    /// From the farthest away a trail smaller than this would only be a dot, m.
    private static let shortest = 1500.0

    public nonisolated let edition: Edition
    /// Both are worked out when they are first needed, as whoever makes this may be on the main thread.
    private lazy var places = Dictionary(edition.hikes.enumerated().map { ($1.id, $0) }) { first, _ in first }
    private lazy var boxes = edition.hikes.map { Bounds($0.lines.lazy.joined()) }
    /// The outlines, once they are worked out.
    public private(set) var ready: Outlines?
    private var working: Task<Outlines?, Never>?
    /// What has to end before the outlines are worked out.
    private let before: Task<Void, Never>?
    private let make: Maker
    private var isStopped = false
    private var squares: [(id: MapTileID, trails: MapTrails)] = []

    typealias Maker = @Sendable (Edition, [Hike.ID: Int], [Bounds]) -> Outlines?

    /// - Parameter before: Such as the end of the one for an older edition. Two at a time would take twice the memory.
    public init(_ edition: Edition, after before: Task<Void, Never>? = nil) {
        self.init(edition, after: before, make: Self.make)
    }

    /// - Parameter make: Another one only in tests.
    init(_ edition: Edition, after before: Task<Void, Never>?, make: @escaping Maker) {
        (self.edition, self.before, self.make) = (edition, before, make)
    }

    /// Working them out the first time takes a moment, and what is in memory can be asked for meanwhile. There are none once
    /// it was stopped.
    public func outlines() async -> Outlines {
        if let ready { return ready }
        guard !isStopped else { return Outlines() }
        let working =
            working
            ?? Task.detached { [edition, places, boxes, before, make] in
                await before?.value
                return Task.isCancelled ? nil : make(edition, places, boxes)
            }
        self.working = working
        let new = await working.value
        self.working = nil
        // It can have been done already when it was stopped.
        guard let new, !isStopped else { return Outlines() }
        ready = new
        return new
    }

    /// Nobody needs its lines any more. Comes back when nothing is worked out for them, and nothing of them is in memory.
    public func stop() async {
        isStopped = true
        (ready, squares) = (nil, [])
        working?.cancel()
        _ = await working?.value
        working = nil
        await before?.value
    }

    /// Nil when it was cancelled.
    static func make(_ edition: Edition, _ places: [Hike.ID: Int], _ boxes: [Bounds]) -> Outlines? {
        let isLarge = boxes.map { box in
            box.south <= box.north
                && Coordinate(latitude: box.south, longitude: box.west).distance(
                    to: Coordinate(latitude: box.north, longitude: box.east)) >= shortest
        }
        // One after the other: side by side they would need 90 MB for a moment, and an app on a watch may not have that.
        let isStopped = { Task.isCancelled }
        let far = TrailLine.outlinesFromAfar(edition.hikes, isStopped: isStopped) { isLarge[$0] }
        if isStopped() { return nil }
        var new = Outlines()
        new.far = MapTrails(far, places: places, step: 700)
        let middle = TrailLine.outlinesFromAfar(edition.hikes, isStopped: isStopped)
        if isStopped() { return nil }
        new.middle = MapTrails(middle, places: places, step: 130)
        let near = TrailLine.outlines(edition.hikes, isStopped: isStopped)
        if isStopped() { return nil }
        new.near = MapTrails(near, places: places)
        return new
    }

    /// The trails that come by a place, by the outline of each, and how far from it, as a share of the world. The nearest
    /// first. `Outlines` have a path that several share only once, with the first of them.
    public func byOutline(at place: WorldPoint, within reach: Double) -> [(trail: Int, distance: Double)] {
        let area = Bounds([
            WorldPoint(x: place.x - reach, y: place.y - reach).coordinate,
            WorldPoint(x: place.x + reach, y: place.y + reach).coordinate,
        ])
        let near = boxes.indices.filter { boxes[$0].meets(area, margin: 0) }.map { edition.hikes[$0] }
        return MapTrails(near, places: places).trails(by: place, within: reach)
    }

    /// What of these squares is in memory already.
    public func known(_ wanted: [MapTileID]) -> [MapTileID: MapTrails] {
        Dictionary(squares.filter { wanted.contains($0.id) }.map { ($0.id, $0.trails) }) { first, _ in first }
    }

    /// The exact lines in and just around some squares, each path once. Every region is unpacked only once for all of them. A
    /// square whose trails can't be read is left out: the outlines are better than nothing.
    public func exact(_ wanted: [MapTileID]) async -> [MapTileID: MapTrails] {
        let wanted = Array(wanted.prefix(Self.kept))
        var found = known(wanted)
        let areas = wanted.filter { found[$0] == nil }.map { (id: $0, area: Bounds($0, margin: 0.05)) }
        let near = areas.map { _, area in
            Set(
                zip(edition.hikes, boxes).filter { hike, box in
                    box.meets(area, margin: Edition.outlineMargin)
                        // A box around a trail says little of a long one.
                        && hike.lines.contains { Bounds($0).meets(area, margin: Edition.outlineMargin) }
                }.map(\.0.id))
        }
        let all = near.reduce(into: Set()) { $0.formUnion($1) }
        guard !areas.isEmpty, let full = try? await edition.inFull(all), !isStopped else {
            return isStopped ? [:] : found
        }
        for ((id, area), near) in zip(areas, near) {
            let trails = MapTrails(TrailLine.once(full.filter { near.contains($0.id) }, in: area), places: places)
            found[id] = trails
            squares.removeAll { $0.id == id }
            squares.append((id, trails))
        }
        // Those that were just asked for are the last to go.
        let (old, new) = (squares.filter { !wanted.contains($0.id) }, squares.filter { wanted.contains($0.id) })
        squares = (old + new).suffix(Self.kept)
        return found
    }

    /// Lets go of what can be read again.
    public func forget() { squares = [] }

    /// Bytes, roughly.
    public var bytes: Int {
        squares.reduce(0) { $0 + $1.trails.bytes }
            + [ready?.far, ready?.middle, ready?.near].compactMap(\.self).reduce(0) { $0 + $1.bytes }
    }
}

extension Bounds {
    /// A square of the map, and so much of its width more on each side.
    init(_ id: MapTileID, margin: Double) {
        let (corner, width) = (id.corner, id.width)
        let a = WorldPoint(x: corner.x - margin * width, y: corner.y - margin * width).coordinate
        let b = WorldPoint(x: corner.x + (1 + margin) * width, y: corner.y + (1 + margin) * width).coordinate
        self.init([a, b])
    }
}
