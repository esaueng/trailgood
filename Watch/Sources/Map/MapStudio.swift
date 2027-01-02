import CoreGraphics
import Foundation
import TrailKit

/// Makes the pictures and the names of the full map, one after the other and never on the main thread. It keeps the last
/// pictures up to a fixed size, so that going back the way one came costs nothing.
actor MapStudio {
    struct Picture: Sendable {
        let id: MapPictureID
        /// The number of the one whose trails are on it.
        let edition: Int
        let image: CGImage
        let trails: Trails
        /// Which files the land is from. Zero is plain land, before they are open.
        let land: Int
        /// Drawn before the trails were there as exactly as this one can have them, so there is a better one to come.
        var isRough: Bool { trails < (id.zoom >= MapStudio.exact ? .exact : .outlines) }
    }

    /// What of the trails is on a picture. The land doesn't wait for them.
    enum Trails: Int, Comparable {
        case none, outlines, exact
        static func < (a: Trails, b: Trails) -> Bool { a.rawValue < b.rawValue }
    }

    /// From here on the outlines of the trails, up to 10 m beside them, are not good enough.
    static let exact = 13.5
    /// Of all pictures together, bytes. Six to eight times what is on the screen.
    static let limit = 14 << 20
    private static let mostLetters = 80

    /// Where a trail is in its list means nothing for any other edition, so that never leaves the studio.
    nonisolated let edition: Edition
    let trails: TrailsOnMap
    private let maps: MapsOnWatch
    private var files: MapFiles?
    private var land = 0
    /// The squares of the land that were drawn once, and those whose names were read. Nothing is noted for them any more.
    private var (drawn, named): (Set<MapTileID>, Set<MapTileID>) = ([], [])
    /// Of all trails, in the order of the edition.
    private lazy var names = edition.hikes.map(MapTrailName.init)
    nonisolated let painter: MapPainter
    private let letters: MapLetters
    private var pictures: [Picture] = []
    private(set) var bytes = 0
    private var written: [(key: String, image: CGImage, size: CGSize)] = []

    init(maps: MapsOnWatch, trails: TrailsOnMap, scale: Double) {
        (self.maps, self.trails, edition) = (maps, trails, trails.edition)
        // From the last time. Whether they are still the ones there are is looked at in `open`.
        files = maps.open
        land = files == nil ? 0 : 1
        (painter, letters) = (MapPainter(scale: scale), MapLetters(scale: scale))
    }

    /// Opens the files of the land. Until that is done the trails are on plain land.
    /// - Returns: What `land` of a picture has to be now.
    func open() async -> Int {
        let now = await maps.files()
        if now !== files { (files, land, drawn, named) = (now, land + 1, [], []) }
        return land
    }

    /// Does something with the land of a square, and notes the first time which file that is from: a map from the iPhone that stops the app
    /// is left aside when it opens again. Nil is plain land.
    private func withLand<Made>(_ square: MapTileID, isNew: Bool, _ work: (MapFiles.Found?) -> Made) -> Made {
        let step = isNew ? files?.file(for: square).flatMap(maps.begin) : nil
        defer { step?.end() }
        return work(files?.tile(for: square))
    }

    // MARK: Pictures

    func picture(_ id: MapPictureID) async -> Picture? {
        let known = pictures.lastIndex { $0.id == id }
        if let known, !pictures[known].isRough, pictures[known].land == land {
            pictures.append(pictures.remove(at: known))
            return pictures.last
        }
        let (lines, exactness) = await lines(id)
        if let known = pictures.last(where: { $0.id == id }), exactness <= known.trails, known.land == land {
            return known
        }
        guard !Task.isCancelled else { return nil }
        let made = autoreleasepool { () -> CGImage? in
            guard let zooms = files?.zooms else { return painter.picture(id, ground: nil, trails: lines) }
            let square = id.square.parent(at: MapPainter.ground(at: id.square.zoom, of: zooms))
            return withLand(square, isNew: drawn.insert(square).inserted) {
                painter.picture(id, ground: $0, trails: lines)
            }
        }
        guard let image = made else { return nil }
        let picture = Picture(id: id, edition: edition.number, image: image, trails: exactness, land: land)
        remove { $0.id == id }
        pictures.append(picture)
        bytes += image.bytesPerRow * image.height
        while bytes > Self.limit, pictures.count > 1 { bytes -= Self.size(pictures.removeFirst()) }
        return picture
    }

    /// For whoever draws it only once: with the land, and with the trails as exactly as they can be had.
    func finished(_ id: MapPictureID) async -> Picture? {
        _ = await open()
        _ = await getExact(for: [id])
        if await lines(id).1 == .none { await getOutlines() }
        return await picture(id)
    }

    /// Lines that lie over the map, with a strip around the screen. It isn't kept here: whoever shows it does.
    func picture(of sketch: MapSketch, at camera: MapCamera, _ size: CGSize) -> CGImage? {
        // Something else may have been asked for since.
        guard !Task.isCancelled else { return nil }
        return autoreleasepool { painter.picture(of: sketch, at: camera, size, margin: MapLayer.margin) }
    }

    private static func size(_ picture: Picture) -> Int { picture.image.bytesPerRow * picture.image.height }

    private func remove(where isGone: (Picture) -> Bool) {
        bytes -= pictures.filter(isGone).reduce(0) { $0 + Self.size($1) }
        pictures.removeAll(where: isGone)
    }

    /// The trails for a picture, as exact as they are in memory.
    private func lines(_ id: MapPictureID) async -> ([MapTrails], Trails) {
        if id.zoom >= Self.exact {
            let squares = Self.squares([id])
            let known = await trails.known(squares)
            if known.count == squares.count { return (Array(known.values), .exact) }
        }
        guard let outlines = await trails.ready else { return ([], .none) }
        return ([Self.outlines(outlines, at: id.zoom)], .outlines)
    }

    /// As long as lines have no dashes nobody can tell the parts of a trail, and the first two don't either.
    static func outlines(_ outlines: TrailsOnMap.Outlines, at zoom: Double) -> MapTrails {
        zoom < 7.8 ? outlines.far : zoom < MapPainter.dashes ? outlines.middle : outlines.near
    }

    /// The squares whose exact lines these pictures need, the first first.
    static func squares(_ ids: [MapPictureID]) -> [MapTileID] {
        var squares: [MapTileID] = []
        for id in ids where id.zoom >= exact {
            let square = id.square.parent(at: TrailsOnMap.level)
            if !squares.contains(square) { squares.append(square) }
        }
        return squares
    }

    /// Works out the outlines of all trails, unless that was done already.
    func getOutlines() async { _ = await trails.outlines() }

    /// Reads the exact lines that are still missing for these pictures.
    /// - Returns: Whether there are any.
    func getExact(for ids: [MapPictureID]) async -> Bool {
        let wanted = Self.squares(ids)
        guard !wanted.isEmpty else { return false }
        return await !trails.exact(wanted).isEmpty
    }

    /// All trails on the path under a finger, and no others.
    /// - Parameter reach: How far from the finger it can be, points.
    func trails(at point: CGPoint, within reach: Double, in camera: MapCamera, _ size: CGSize) async -> [Hike] {
        let place = camera.place(at: point, in: size)
        let metre = 1 / camera.metres / camera.world
        let reach = reach / camera.world
        // On one path they are a few points apart at most.
        var apart = 3 / camera.world
        var near: [Int: Double] = [:]
        if camera.zoom >= Self.exact, let lines = await exactLines(around: place, within: reach) {
            for lines in lines {
                for (trail, distance) in lines.trails(by: place, within: reach) {
                    near[trail] = min(near[trail] ?? .infinity, distance)
                }
            }
        } else {
            // An outline is up to 10 m beside its trail, so two of one path can be twice as far from each other.
            apart = max(apart, 20 * metre)
            near = Dictionary(
                uniqueKeysWithValues: await trails.byOutline(at: place, within: reach + 10 * metre))
        }
        guard let nearest = near.values.min() else { return [] }
        return near.filter { $0.value <= nearest + apart }.map(\.key).sorted().map { edition.hikes[$0] }
    }

    /// Nil when they can't be read.
    private func exactLines(around place: WorldPoint, within reach: Double) async -> [MapTrails]? {
        var squares: [MapTileID] = []
        for (x, y) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
            let corner = WorldPoint(x: place.x + x * reach, y: place.y + y * reach)
            let square = MapTileID(zoom: TrailsOnMap.level, at: corner)
            if !squares.contains(square) { squares.append(square) }
        }
        let found = await trails.exact(squares)
        return found.count == squares.count ? Array(found.values) : nil
    }

    /// The lines in a view, for the names of the trails.
    func lines(in camera: MapCamera, _ size: CGSize) async -> [MapTrails] {
        if camera.zoom >= Self.exact {
            let squares = Self.squares(
                MapPictureID.covering(camera, step: MapPictureID.step(camera.zoom), size: size))
            let known = await trails.known(squares)
            if !squares.isEmpty, known.count == squares.count { return Array(known.values) }
        }
        return [await trails.outlines().near]
    }

    /// Lets go of all that can be made again.
    func forget() async {
        (pictures, bytes, written) = ([], 0, [])
        files?.forget()
        await trails.forget()
    }

    // MARK: Names

    /// The names there is room for on a view, and the trails in it.
    /// - Parameters:
    ///   - taken: What has to stay clear, in points of the screen.
    ///   - shown: The names that are there now, by their `id`.
    ///   - hidden: Trails that are named elsewhere, such as on the card.
    func names(
        in camera: MapCamera, _ size: CGSize, clear taken: [CGRect], shown: Set<String>,
        without hidden: Set<Hike.ID> = []
    ) async -> (names: [MapName], trails: [(trail: Hike, place: WorldPoint)]) {
        var wishes = ground(camera, size)
        var inSight: [(trail: Hike, place: WorldPoint)] = []
        if camera.zoom > 10, await trails.ready != nil {
            let least = camera.place(at: CGPoint(x: 8, y: 8), in: size)
            let most = camera.place(at: CGPoint(x: size.width - 8, y: size.height - 20), in: size)
            let seen = await trails(from: least, to: most, camera, size)
            func far(_ place: WorldPoint) -> Double {
                hypot(place.x - camera.middle.x, place.y - camera.middle.y)
            }
            inSight = seen.map { (trail: $0.key, place: $0.value.place) }
                .sorted { (far($0.place), $0.trail) < (far($1.place), $1.trail) }
                .map { (edition.hikes[$0.trail], $0.place) }
            for (trail, seen) in seen where camera.zoom > 11.8 && !hidden.contains(edition.hikes[trail].id) {
                wishes.append(
                    MapNameWish(trail: names[trail], length: seen.length * camera.world, at: seen.place))
            }
        }
        let shown = Set(shown.map { $0.split(separator: "|").dropLast().joined(separator: "|") })
        let placed = MapNameLayout.names(wishes, in: camera, size, clear: taken, shown: shown) { wish in
            let key = "\(wish.key)|\(wish.style.size)|\(wish.style.color)|\(String(describing: wish.mark))"
            if let index = written.lastIndex(where: { $0.key == key }) {
                written.append(written.remove(at: index))
            } else if let new = letters.picture(wish) {
                written.append((key, new.image, new.size))
                if written.count > Self.mostLetters { written.removeFirst() }
            } else {
                return nil
            }
            return written.last.map { ($0.image, $0.size) }
        }
        return (placed, inSight)
    }

    /// The trails in an area of the world: how much of each is there, and a place on it.
    func trails(
        from least: WorldPoint, to most: WorldPoint, _ camera: MapCamera, _ size: CGSize
    ) async -> [Int: (length: Double, place: WorldPoint)] {
        var all: [Int: (length: Double, place: WorldPoint)] = [:]
        for lines in await lines(in: camera, size) {
            all.merge(lines.trails(from: least, to: most)) { $0.length > $1.length ? $0 : $1 }
        }
        return all
    }

    private func ground(_ camera: MapCamera, _ size: CGSize) -> [MapNameWish] {
        guard let zooms = files?.zooms else { return [] }
        let step = MapPictureID.step(camera.zoom)
        var seen: Set<MapTileID> = []
        var wishes: [MapNameWish] = []
        let world = camera.world
        for id in MapPictureID.covering(camera, step: step, size: size) {
            // One closer than the land is drawn from: there is room for more names than there are from as far away.
            let square = id.square.parent(at: MapPainter.ground(at: id.square.zoom + 1, of: zooms))
            guard let found = withLand(square, isNew: named.insert(square).inserted, { $0 }),
                seen.insert(found.id).inserted
            else { continue }
            let tile = found.tile
            let unit = found.id.width / Double(tile.extent)
            let corner = found.id.corner
            func place(_ point: SIMD2<Int16>) -> WorldPoint {
                WorldPoint(x: corner.x + Double(point.x) * unit, y: corner.y + Double(point.y) * unit)
            }
            let (a, b) = (camera.place(at: .zero, in: size), camera.place(at: CGPoint(size), in: size))
            func isIn(_ place: WorldPoint) -> Bool {
                place.x >= a.x && place.x <= b.x && place.y >= a.y && place.y <= b.y
            }
            for feature in tile.features where feature.shape != .areas {
                let parts = tile.parts[Int(feature.parts.lowerBound)..<Int(feature.parts.upperBound)]
                let name = feature.name.map { tile.names[Int($0)] }
                if feature.shape == .points {
                    guard let first = parts.first else { continue }
                    let place = place(tile.points[Int(first.points.lowerBound)])
                    guard isIn(place),
                        let wish = MapNameWish(feature.kind, name, rank: feature.rank, at: place, zoom: camera.zoom)
                    else { continue }
                    wishes.append(wish)
                } else if let name {
                    // On its longest part in sight, halfway along.
                    var best: (length: Double, places: [WorldPoint]) = (0, [])
                    for part in parts {
                        let (least, most) = (place(part.least), place(part.most))
                        guard least.x <= b.x, most.x >= a.x, least.y <= b.y, most.y >= a.y else { continue }
                        var (length, inside) = (0.0, [WorldPoint]())
                        for point in tile.points[Int(part.points.lowerBound)..<Int(part.points.upperBound)] {
                            let place = place(point)
                            guard isIn(place) else { continue }
                            if let last = inside.last { length += hypot(place.x - last.x, place.y - last.y) * world }
                            inside.append(place)
                        }
                        if length > best.length { best = (length, inside) }
                    }
                    guard best.length > 0,
                        let wish = MapNameWish(
                            line: feature.kind, name, length: best.length,
                            at: Self.halfway(best.places), zoom: camera.zoom)
                    else { continue }
                    wishes.append(wish)
                }
            }
        }
        return wishes
    }

    private static func halfway(_ line: [WorldPoint]) -> WorldPoint {
        let steps = zip(line, line.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var left = steps.reduce(0, +) / 2
        for (index, step) in steps.enumerated() {
            guard left > step else {
                let (a, b, share) = (line[index], line[index + 1], step > 0 ? left / step : 0)
                return WorldPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
            }
            left -= step
        }
        return line[line.count / 2]
    }
}

extension CGPoint {
    fileprivate init(_ size: CGSize) { self.init(x: size.width, y: size.height) }
}
