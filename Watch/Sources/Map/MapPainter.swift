import CoreGraphics
import Foundation
import TrailKit

/// Draws squares of the full map into pictures: the land as calm as it can be, and the trails on it. It has only Core
/// Graphics, so it works on any thread.
struct MapPainter: Sendable {
    /// Pixels for each point of the screen.
    var scale = 2.0

    /// The colors of the app's own dark map, which `style-dark.json` has for the iPhone. DESIGN.md says what they are for.
    enum Paint {
        static let land = 0x19211C
        static let areas: [(kind: MapTile.Kind, color: Int)] = [
            (.park, 0x1C2820), (.builtUp, 0x262A29), (.field, 0x1F251D), (.wood, 0x21362A), (.wetland, 0x1B3330),
            (.sand, 0x3F3926),
        ]
        static let water = 0x123A52
        static let stream = 0x2D6A8D
        static let edge = 0x0C1210
        static let path = 0x6E6A59
        static let track = 0x5F5E4F
        static let rail = 0x454D47
        static let service = 0x414A44
        static let minor = 0x4D5751
        static let major = 0x626C64
        static let highway = 0x7E7B60
    }

    /// Between numbers that are known for some zooms.
    static func mix(_ zoom: Double, _ stops: (zoom: Double, value: Double)...) -> Double {
        guard let first = stops.first, let last = stops.last else { return 0 }
        if zoom <= first.zoom { return first.value }
        for (a, b) in zip(stops, stops.dropFirst()) where zoom <= b.zoom {
            return a.value + (b.value - a.value) * (zoom - a.zoom) / (b.zoom - a.zoom)
        }
        return last.value
    }

    /// The zoom of the squares in the files that a map at this zoom is drawn from: a little farther out than it could be, as
    /// a small screen has no room for more.
    static func ground(at level: Int, of zooms: ClosedRange<Int>) -> Int {
        min(max(level - 1, zooms.lowerBound), zooms.upperBound)
    }

    // MARK: A picture

    /// - Parameters:
    ///   - ground: The square of the files that it is in. Nil draws plain land.
    ///   - trails: All that may come by. Those outside are left out quickly.
    func picture(_ id: MapPictureID, ground: MapFiles.Found?, trails: [MapTrails]) -> CGImage? {
        let frame = id.pixels(scale)
        let (width, height) = (Int(frame.width), Int(frame.height))
        guard width > 0, height > 0, width <= 1024, height <= 1024,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // From the top, as the map counts.
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(Self.color(Paint.land))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let ground { draw(ground, id.zoom, frame, in: context) }
        for trails in trails { draw(trails, id.zoom, frame, in: context) }
        return context.makeImage()
    }

    private func fill(_ areas: Strokes?, _ color: Int, in context: CGContext) {
        guard let areas else { return }
        context.setFillColor(Self.color(color))
        for path in areas.paths {
            context.addPath(path)
            // Where two of a kind lie over each other they are still that kind, so not by even and odd.
            context.fillPath(using: .winding)
        }
    }

    /// Lines of one look in paths of a few hundred points. Core Graphics takes many times as long for one path with all of
    /// them: ten seconds for the trails of the state.
    private struct Strokes {
        private(set) var paths: [CGMutablePath] = []
        private var room = 0

        /// The path to add so many points to.
        /// - Parameter isWhole: An area with holes has to stay in one path.
        mutating func path(for count: Int, isWhole: Bool = false) -> CGMutablePath {
            if paths.isEmpty || !isWhole && room <= 0 {
                paths.append(CGMutablePath())
                room = 300
            }
            room -= count
            return paths[paths.count - 1]
        }
    }

    static func color(_ hex: Int, _ alpha: Double = 1) -> CGColor {
        CGColor(
            srgbRed: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, alpha: alpha)
    }

    // MARK: The land

    private func draw(_ ground: MapFiles.Found, _ zoom: Double, _ frame: CGRect, in context: CGContext) {
        let tile = ground.tile
        let world = MapCamera.world(at: zoom) * scale
        // From the numbers of the tile to pixels of the picture.
        let size = ground.id.width * world / Double(tile.extent)
        let (left, top) = (ground.id.corner.x * world - frame.minX, ground.id.corner.y * world - frame.minY)

        var paths: [MapTile.Kind: Strokes] = [:]
        // What can be seen, with the width of a wide road around it, in the numbers of the tile.
        let margin = 12 * scale
        let (minX, minY) = ((-margin - left) / size, (-margin - top) / size)
        let (maxX, maxY) = ((frame.width + margin - left) / size, (frame.height + margin - top) / size)
        for feature in tile.features where feature.shape != .points && isDrawn(feature.kind, zoom) {
            var strokes = paths.removeValue(forKey: feature.kind) ?? Strokes()
            defer { paths[feature.kind] = strokes }
            for part in tile.parts[Int(feature.parts.lowerBound)..<Int(feature.parts.upperBound)]
            where Double(part.least.x) <= maxX && Double(part.most.x) >= minX && Double(part.least.y) <= maxY
                && Double(part.most.y) >= minY
            {
                // A pond of less than a pixel only costs time.
                if feature.shape == .areas,
                    Double(max(Int32(part.most.x) - Int32(part.least.x), Int32(part.most.y) - Int32(part.least.y)))
                        * size
                        < 1
                {
                    continue
                }
                let points = tile.points[Int(part.points.lowerBound)..<Int(part.points.upperBound)]
                let path = strokes.path(for: points.count, isWhole: feature.shape == .areas)
                var isFirst = true
                var last = CGPoint.zero
                for (index, point) in zip(points.indices, points) {
                    let place = CGPoint(x: left + Double(point.x) * size, y: top + Double(point.y) * size)
                    if isFirst {
                        path.move(to: place)
                        (isFirst, last) = (false, place)
                    } else if abs(place.x - last.x) + abs(place.y - last.y) >= 0.75 || index == points.endIndex - 1 {
                        path.addLine(to: place)
                        last = place
                    }
                }
                if feature.shape == .areas { path.closeSubpath() }
            }
        }

        for (kind, color) in Paint.areas {
            fill(paths[kind], color, in: context)
        }
        func stroke(_ kind: MapTile.Kind, _ color: Int, _ width: Double, dash: [Double] = []) {
            guard width > 0, let strokes = paths[kind] else { return }
            for path in strokes.paths { line(path, color, width, dash: dash, in: context) }
        }
        stroke(.stream, Paint.stream, Self.mix(zoom, (11, 0.5), (15, 1.6)))
        stroke(.river, Paint.stream, Self.mix(zoom, (8, 0.6), (12, 1.3), (16, 3)))
        fill(paths[.water], Paint.water, in: context)
        stroke(.path, Paint.path, Self.mix(zoom, (13, 0.7), (16, 1.4)), dash: [2.5, 3])
        stroke(.track, Paint.track, Self.mix(zoom, (13, 0.8), (16, 1.7)), dash: [6, 3])
        let small = Self.mix(zoom, (11, 0.4), (13, 0.9), (15, 2.4), (17, 5))
        let large = Self.mix(zoom, (7, 0.6), (11, 1.5), (14, 3.6), (17, 7))
        stroke(.rail, Paint.rail, 0.9, dash: [5, 3])
        if zoom > 14 {
            stroke(.service, Paint.edge, small * 0.7 + 1.4)
            stroke(.minor, Paint.edge, small + 1.6)
        }
        if zoom > 9 {
            stroke(.major, Paint.edge, large + 1.4)
            stroke(.highway, Paint.edge, large * 1.2 + 1.4)
        }
        stroke(.service, Paint.service, small * 0.7)
        stroke(.minor, Paint.minor, small)
        stroke(.major, Paint.major, large)
        stroke(.highway, Paint.highway, large * 1.2)
    }

    /// What there is no room for from so far away is not even looked at.
    private func isDrawn(_ kind: MapTile.Kind, _ zoom: Double) -> Bool {
        switch kind {
        // In a town every sidewalk is a path. From farther out they only cost time.
        case .path: zoom > 13.7
        case .track: zoom > 12.6
        case .service: zoom > 14
        case .minor: zoom > 11
        case .major: zoom > 7.5
        default: true
        }
    }

    private func line(
        _ path: CGPath, _ color: Int, _ width: Double, dash: [Double] = [], phase: Double = 0, cap: CGLineCap = .butt,
        in context: CGContext
    ) {
        context.setStrokeColor(Self.color(color))
        context.setLineWidth(width * scale)
        context.setLineCap(cap)
        context.setLineJoin(width < 1.5 ? .bevel : .round)
        context.setLineDash(phase: phase * scale, lengths: dash.map { $0 * scale })
        context.addPath(path)
        context.strokePath()
    }

    // MARK: The trails

    /// Lines on the watch are so much wider than on the iPhone.
    static let wide = 1.3
    /// From here on a line has dashes. Farther out they would run into each other.
    static let dashes = 10.0

    /// How wide a line of the trails is, of what it is from close up.
    static func width(at zoom: Double) -> Double { mix(zoom, (10, 0.6), (12, 0.8), (14, 1)) }

    /// The dark edge of these trails alone, so wide that nothing of another line on their path is left beside them.
    func cover(_ trails: MapTrails, _ zoom: Double, width: Double, _ frame: CGRect, in context: CGContext) {
        let size = MapCamera.world(at: zoom) * scale / MapTrails.world
        let screen = frame.insetBy(dx: -width * scale, dy: -width * scale)
        var edges = Strokes()
        for piece in trails.pieces {
            let box = CGRect(
                x: Double(piece.least.x) * size, y: Double(piece.least.y) * size,
                width: Double(piece.most.x - piece.least.x) * size, height: Double(piece.most.y - piece.least.y) * size)
            // One that is straight has a box without a width or height.
            guard box.insetBy(dx: -1, dy: -1).intersects(screen) else { continue }
            let points = trails.points[Int(piece.points.lowerBound)..<Int(piece.points.upperBound)].map {
                CGPoint(x: Double($0.x) * size - frame.minX, y: Double($0.y) * size - frame.minY)
            }
            let path = edges.path(for: points.count)
            path.move(to: points[0])
            path.addLines(points)
        }
        for path in edges.paths { line(path, MapLine.other.edgeColor.dark, width, cap: .round, in: context) }
    }

    /// - Parameter frame: What of the map at this zoom is on the picture, in pixels.
    func draw(_ trails: MapTrails, _ zoom: Double, _ frame: CGRect, in context: CGContext) {
        let size = MapCamera.world(at: zoom) * scale / MapTrails.world
        var unbroken: [MapTrails.Look: Strokes] = [:]
        var dashed: [(look: MapTrails.Look, path: CGPath, start: Double)] = []
        var edges = Strokes()
        let hasDashes = zoom >= Self.dashes
        let margin = 8 * scale
        for line in trails.lines {
            let isDashed = hasDashes && (!line.isShort || zoom >= 14)
            var next = Int32(-1)
            var now: [CGMutablePath] = []
            for index in line.pieces {
                let piece = trails.pieces[Int(index)]
                guard Double(piece.least.x) * size - frame.minX <= frame.width + margin,
                    Double(piece.most.x) * size - frame.minX >= -margin,
                    Double(piece.least.y) * size - frame.minY <= frame.height + margin,
                    Double(piece.most.y) * size - frame.minY >= -margin
                else { continue }
                let points = trails.points[Int(piece.points.lowerBound)..<Int(piece.points.upperBound)].map {
                    CGPoint(x: Double($0.x) * size - frame.minX, y: Double($0.y) * size - frame.minY)
                }
                if index == next {
                    for path in now { path.addLines(points) }
                } else {
                    now = []
                    if isDashed {
                        // Each has its own beginning, so that the dashes go on from one picture to the next.
                        let path = CGMutablePath()
                        dashed.append((line.look, path, piece.start * size / scale))
                        now.append(path)
                    } else {
                        now.append(unbroken[line.look, default: Strokes()].path(for: points.count))
                    }
                    if hasDashes { now.append(edges.path(for: points.count)) }
                    for path in now {
                        path.move(to: points[0])
                        path.addLines(points)
                    }
                }
                next = index + 1
            }
        }
        let share = Self.width(at: zoom) * Self.wide
        let edge = Self.mix(zoom, (10, 0.3), (14, 1)) * Self.wide
        for path in edges.paths {
            line(path, MapLine.other.edgeColor.dark, MapLine.other.edge * edge, cap: .round, in: context)
        }
        // The later ones lie over the others: a closure is never hidden.
        for look in MapTrails.Look.allCases {
            let style = MapLine.style(of: look)
            if let strokes = unbroken[look], let first = style.first {
                // Where no piece can be told from the next, a trail that is closed somewhere has the color of a closed one.
                let color = look == .somewhereClosed ? MapLine.otherClosed.color : first.color
                let width =
                    hasDashes
                    ? first.width * share : Self.mix(zoom, (5, 0.9), (8, 1.3), (Self.dashes, first.width * share))
                for path in strokes.paths { line(path, color.dark, width, cap: .round, in: context) }
            }
            for part in dashed where part.look == look {
                for style in style {
                    // Dashes are as long as they are wide apart: thinner from farther out, and not shorter.
                    let dash = style.dots.map { [0.01, $0] } ?? style.dash
                    let cap: CGLineCap = style.dots != nil ? .round : .butt
                    line(
                        part.path, style.color.dark, style.width * share, dash: dash.map { $0 * Self.wide },
                        phase: part.start, cap: cap, in: context)
                }
            }
        }
    }
}

extension MapLine {
    /// How a trail looks on a map of all of them. The later ones lie over the first.
    static func style(of look: MapTrails.Look) -> [MapLine] {
        switch look {
        case .noneListed: [other]
        case .mayBePrivate: [otherDots]
        case .somewhereClosed: [otherPartlyClosed, otherPartlyClosedMiddle, otherPartlyClosedStart]
        case .closed: [otherClosed]
        }
    }
}

extension CGMutablePath {
    /// On from where it is.
    fileprivate func addLines(_ points: [CGPoint]) {
        for point in points.dropFirst() { addLine(to: point) }
    }
}
