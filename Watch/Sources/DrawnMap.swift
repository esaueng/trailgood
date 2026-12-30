import SwiftUI
import TrailKit

/// The map of the watch, drawn from the lines alone. In DESIGN.md's dark colors, with lines 1.3 times as wide.
struct DrawnMap: View {
    struct Me: Equatable {
        var place: Coordinate
        /// Degrees true. Nil when the watch doesn't know.
        var facing: Double?
        /// Only where the hiker was when they were last seen.
        var isOld = false
    }

    /// What part of it is on the screen.
    enum Sight: Equatable {
        /// Everything, as large as it fits.
        case whole
        /// Around the hiker, with so many points for each meter. `height` is where on the screen they are, from 0, the top, to 1.
        case around(scale: Double, height: Double)
        /// Over the full map, which has the land and all other trails.
        case over(MapCamera)
    }
    /// With the wrist down only the lines are left, thin and dark.
    enum Mood { case bright, faded, dimmed }

    let ground: MapGround
    var walked: [[Coordinate]] = []
    /// The way back, when it is to be seen.
    var back: [Coordinate] = []
    /// What is still to come of a walk to follow. Nil when there is none.
    var ahead: [[Coordinate]]?
    /// Closed too, but only another trail on the same path says so.
    var closedByOthers: [[Coordinate]] = []
    /// What the full map has in red around the hike. It is drawn as there, over the lines of the hike.
    var closures: ClosuresAround?
    var me: Me?
    /// The nearest place on the trail, for a hiker who is off it and may go straight there.
    var toTrail: Coordinate?
    /// Where the hike began, to be marked.
    var start: Coordinate?
    var sight = Sight.whole
    var mood = Mood.bright
    /// Free of the walk at the edges of a whole map.
    var margin = EdgeInsets(top: 18, leading: 18, bottom: 18, trailing: 18)

    /// Smaller lines and dot, for a map that isn't on the whole screen.
    var share = 1.0

    /// How much wider the lines are than on the phone. From far away the full map needs thinner ones.
    private var wide: Double {
        if case .over(let camera) = sight { return Self.wide(at: camera.zoom) }
        return (mood == .dimmed ? 0.75 : 1.3) * share
    }
    nonisolated private static func wide(at zoom: Double) -> Double { 1.3 * MapPainter.mix(zoom, (8, 0.5), (13, 1)) }

    /// How far from a hike its lines, with their edges, can cover a red one of the full map: at the farthest zoom of the
    /// smallest watch, and at the farthest that has the near closures. In the south of the state, where a point is most meters.
    static let reach: ClosuresAround.Reach = {
        let edge = [MapLine.walk, .walked, .back, .unknown].map(\.edge).max() ?? 0
        func reach(at zoom: Double) -> Double {
            // All of the red line is outside only when half of its own width is too.
            (edge * wide(at: zoom) + MapLine.otherClosed.width * MapPainter.wide) / 2
                * MapCamera.metres(ofPointAt: MapCamera.state.most, zoom: zoom)
        }
        let farthest = MapCamera.farthest(CGSize(width: 162, height: 197))
        return .init(near: reach(at: MapPainter.dashes), fromAfar: reach(at: farthest))
    }()
    private var isOverMap: Bool { if case .over = sight { true } else { false } }

    var body: some View {
        Canvas { context, size in
            if mood == .bright { return draw(in: context, size) }
            // Darker as one picture, so that no line shows through another.
            var context = context
            context.opacity = 0.55
            context.drawLayer { draw(in: $0, size) }
        }
        .background(isOverMap ? .clear : mood == .dimmed ? .black : Color(hex: Shade.land.dark))
    }

    private func draw(in context: GraphicsContext, _ size: CGSize) {
        let view = view(size)
        func stroke(_ lines: MapGround.Lines, _ line: MapLine, in context: GraphicsContext) {
            let path = lines.path(in: view, size: size)
            guard !path.isEmpty else { return }
            if line.edge > 0 {
                let style = StrokeStyle(lineWidth: line.edge * wide, lineCap: .round, lineJoin: .round)
                context.stroke(path, with: .color(Color(hex: line.edgeColor.dark)), style: style)
            }
            let dash = line.dots.map { [0, $0] } ?? line.dash
            context.stroke(
                path, with: .color(Color(hex: line.color.dark)),
                style: StrokeStyle(
                    lineWidth: line.width * wide, lineCap: .round, lineJoin: .round, dash: dash.map { $0 * wide }))
        }
        if isPicked {
            // Under all lines of it, also where nothing of it looks like a way to follow.
            let halo = StrokeStyle(lineWidth: 13 * wide, lineCap: .round, lineJoin: .round)
            for lines in [ground.walk, ground.other, ground.otherDots, ground.closed] {
                context.stroke(lines.path(in: view, size: size), with: .color(.ink), style: halo)
            }
        }
        // The full map has them already.
        if !isOverMap || isPicked {
            stroke(ground.other, .other, in: context)
            stroke(ground.otherDots, .otherDots, in: context)
        }
        func drawWay(in context: GraphicsContext) {
            stroke(ground.unknown, .unknown, in: context)
            // On a walk to follow only what is still to come looks like it.
            if ahead == nil {
                stroke(ground.walk, .walk, in: context)
            } else if !isOverMap {
                stroke(ground.quietWalk.rest, .other, in: context)
                stroke(ground.quietWalk.dots, .otherDots, in: context)
            }
            stroke(ground.lines(walked, thinned: true), .walked, in: context)
            if let ahead { stroke(ground.lines(ahead), .walk, in: context) }
            stroke(ahead.map(ground.dots) ?? ground.walkDots, .walkDots, in: context)
        }
        let closures = closuresInSight(size)
        if let closures, closures.camera.zoom >= MapPainter.dashes {
            // Beside the red nothing is left that looks like a way to follow. In a layer that covers only the lines of the
            // hike, and no open trail of the map beside a closed one.
            context.drawLayer { layer in
                drawWay(in: layer)
                layer.withCGContext {
                    $0.setBlendMode(.sourceAtop)
                    MapPainter(scale: 1).cover(
                        closures.trails, closures.camera.zoom, width: closures.width, closures.frame, in: $0)
                }
            }
        } else {
            // From farther out nobody can tell a closed trail from an open one beside it, so the way stays under the red.
            drawWay(in: context)
        }
        // Whoever goes back is led along it, closed or not, so it stays in sight on both sides of the red.
        stroke(ground.lines([back]), .back, in: context)
        if let closures {
            // In points, as the view has its own pixels.
            context.withCGContext {
                MapPainter(scale: 1).draw(closures.trails, closures.camera.zoom, closures.frame, in: $0)
            }
        }
        stroke(ground.closed, .closed, in: context)
        stroke(ground.lines(closedByOthers), .closed, in: context)
        drawSigns(in: context, view, size)
        if let start {
            let place = ground.point(start).applying(view)
            let dot = Path(ellipseIn: CGRect(x: place.x - 6, y: place.y - 6, width: 12, height: 12))
            context.stroke(dot, with: .color(Color(hex: Shade.mapEdge.dark)), lineWidth: 5)
            context.fill(dot, with: .color(.ink))
        }
        drawWayToTrail(in: context, view)
        drawMe(in: context, view)
    }

    /// What the full map has in red around the hike at this zoom, where on it the screen is, and how wide the green line of the
    /// hike can be around the red one. Not more, as beside it can be an open way.
    private func closuresInSight(
        _ size: CGSize
    ) -> (trails: MapTrails, camera: MapCamera, frame: CGRect, width: Double)? {
        guard case .over(let camera) = sight, let closures else { return nil }
        let trails =
            camera.zoom < MapPainter.dashes
            ? closures.fromAfar : camera.zoom < MapStudio.exact ? closures.near : closures.exact ?? closures.near
        guard !trails.lines.isEmpty else { return nil }
        let corner = CGPoint(
            x: camera.middle.x * camera.world - size.width / 2, y: camera.middle.y * camera.world - size.height / 2)
        // The same way can be up to 10 m beside this one: as an outline, and with the points that the iPhone has.
        let width = MapLine.walk.width * wide + 2 * 10 / camera.metres + 0.5
        return (trails, camera, CGRect(origin: corner, size: size), width)
    }

    /// From meters east and south to points on the screen.
    private func view(_ size: CGSize) -> CGAffineTransform {
        func around(_ me: Me, _ scale: Double, height: Double, turn: Double) -> CGAffineTransform {
            let place = ground.point(me.place)
            return CGAffineTransform(translationX: size.width / 2, y: size.height * height)
                .scaledBy(x: scale, y: scale).rotated(by: -turn * .pi / 180).translatedBy(x: -place.x, y: -place.y)
        }
        switch (sight, me) {
        // Up is the way the hiker walks.
        case (.around(let scale, let height), let me?): return around(me, scale, height: height, turn: me.facing ?? 0)
        case (.over(let camera), _): return ground.view(in: camera, size)
        default:
            let (box, scale) = whole(size)
            return CGAffineTransform(
                translationX: (size.width + margin.leading - margin.trailing) / 2,
                y: (size.height + margin.top - margin.bottom) / 2
            ).scaledBy(x: scale, y: scale).translatedBy(x: -box.midX, y: -box.midY)
        }
    }

    /// All of the hike, and how many points there are then for each meter.
    private func whole(_ size: CGSize) -> (box: CGRect, scale: Double) {
        let box = walked.isEmpty || !isOver && !ground.hasNoTrail ? ground.box : ground.box(of: walked)
        return (box, Self.scale(of: box, in: size, margin))
    }

    static func scale(of box: CGRect, in size: CGSize, _ margin: EdgeInsets) -> Double {
        min(
            max(size.width - margin.leading - margin.trailing, 1) / max(box.width, 1),
            max(size.height - margin.top - margin.bottom, 1) / max(box.height, 1), 1.5)
    }

    /// The trail stands out from all others on the full map.
    var isPicked = false
    /// After the hike the map is as large as the way the hiker went.
    var isOver = false

    /// The `closed` sign, once where several would cover each other.
    private func drawSigns(in context: GraphicsContext, _ view: CGAffineTransform, _ size: CGSize) {
        let across = 24.0
        var drawn: [CGPoint] = []
        for middle in ground.closed.middles(in: view, size: size)
        where drawn.allSatisfy({ hypot($0.x - middle.x, $0.y - middle.y) > across * 1.5 }) {
            drawn.append(middle)
            let sign = Path { path in
                path.addLines(
                    (0..<8).map { corner in
                        let turn = (Double(corner) + 0.5) * .pi / 4
                        return CGPoint(x: middle.x + across / 2 * cos(turn), y: middle.y + across / 2 * sin(turn))
                    })
                path.closeSubpath()
            }
            context.stroke(sign, with: .color(Color(hex: Shade.mapEdge.dark)), lineWidth: 4)
            context.fill(sign, with: .color(.stop))
            let bar = CGRect(
                x: middle.x - across * 0.267, y: middle.y - across * 0.075, width: across * 0.533, height: across * 0.15
            )
            context.fill(Path(bar), with: .color(Color(hex: Shade.mapEdge.dark)))
        }
    }

    /// Only where the hiker may go straight there.
    private func drawWayToTrail(in context: GraphicsContext, _ view: CGAffineTransform) {
        guard let me, let toTrail else { return }
        let path = Path { path in
            path.move(to: ground.point(toTrail).applying(view))
            path.addLine(to: ground.point(me.place).applying(view))
        }
        let (edge, color) = (Color(hex: Shade.mapEdge.dark), Color(hex: Shade.ink.dark))
        context.stroke(path, with: .color(edge), style: StrokeStyle(lineWidth: 8, lineCap: .round))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, dash: [0.1, 9]))
    }

    private func drawMe(in context: GraphicsContext, _ view: CGAffineTransform) {
        guard let me else { return }
        let place = ground.point(me.place).applying(view)
        if me.isOld {
            let dot = Path(ellipseIn: CGRect(x: place.x - 7, y: place.y - 7, width: 14, height: 14))
            context.fill(dot, with: .color(Color(hex: Shade.mapEdge.dark)))
            return context.stroke(dot, with: .color(.soft), lineWidth: 3)
        }
        guard let facing = me.facing else {
            let half = 9 * share
            let dot = Path(ellipseIn: CGRect(x: place.x - half, y: place.y - half, width: 2 * half, height: 2 * half))
            context.stroke(dot, with: .color(.white), lineWidth: 6 * share)
            return context.fill(dot, with: .color(Color(hex: Shade.you.light)))
        }
        var here = context
        here.translateBy(x: place.x, y: place.y)
        // Up on the screen is already the way the hiker faces, but not where north is.
        if case .around = sight {} else { here.rotate(by: .degrees(facing)) }
        here.draw(Image("you"), in: CGRect(x: -20, y: -20, width: 40, height: 40))
    }
}

/// The lines of a hike in meters, worked out once: a map that moves with the hiker only looks at them from elsewhere.
final class MapGround {
    /// Lines in short pieces, so that only those on the screen are drawn.
    struct Lines {
        private var pieces: [(points: [CGPoint], box: CGRect)] = []

        init(_ lines: [[CGPoint]]) {
            for line in lines where line.count >= 2 {
                for start in stride(from: 0, to: line.count - 1, by: 40) {
                    // One point of the next, so that there is no gap.
                    let points = Array(line[start...min(start + 40, line.count - 1)])
                    pieces.append((points, Self.box(points)))
                }
            }
        }

        static func box(_ points: some Sequence<CGPoint>) -> CGRect {
            points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        }

        var box: CGRect { pieces.reduce(CGRect.null) { $0.union($1.box) } }

        func path(in view: CGAffineTransform, size: CGSize) -> Path {
            let screen = CGRect(origin: .zero, size: size).insetBy(dx: -12, dy: -12)
            return Path { path in
                var last: CGPoint?
                for piece in pieces where screen.intersects(piece.box.applying(view).insetBy(dx: -1, dy: -1)) {
                    // Going on where the last piece ended keeps the dashes even.
                    if piece.points[0] != last { path.move(to: piece.points[0].applying(view)) }
                    // From far away all of it can be one dot.
                    if max(piece.box.width, piece.box.height) * abs(view.a) < 2, view.b == 0 {
                        path.addLine(to: piece.points[piece.points.count - 1].applying(view))
                    } else {
                        for point in piece.points.dropFirst() { path.addLine(to: point.applying(view)) }
                    }
                    last = piece.points.last
                }
            }
        }

        /// The middle of each piece that is on the screen.
        func middles(in view: CGAffineTransform, size: CGSize) -> [CGPoint] {
            pieces.map { $0.points[$0.points.count / 2].applying(view) }
                .filter { CGRect(origin: .zero, size: size).contains($0) }
        }
    }

    let walk: Lines
    /// The same as other trails.
    let quietWalk: (rest: Lines, dots: Lines)
    /// On land that may be private.
    let walkDots: Lines
    let other: Lines
    let otherDots: Lines
    let closed: Lines
    /// Of a route, on no trail we know.
    let unknown: Lines
    let box: CGRect
    /// The trails are only what is around the hiker.
    let hasNoTrail: Bool
    let hike: Hike?
    private let middle: Coordinate
    private let narrow: Double
    private var thin: (counts: [Int], lines: [[CGPoint]]) = ([], [])

    /// A route before the hike, as large as it is. Also one that can't be walked, to show why.
    convenience init(_ plan: RoutePlan) { self.init(plan.hike, plan.drawn, around: plan.route.line) }

    convenience init(_ hike: Hike?, or walked: [[Coordinate]] = [], from place: Coordinate? = nil) {
        self.init(hike, hike?.drawn ?? Hike.Drawn(), or: walked, from: place)
    }

    private init(
        _ hike: Hike?, _ drawn: Hike.Drawn, or walked: [[Coordinate]] = [], from place: Coordinate? = nil,
        around route: [Coordinate]? = nil
    ) {
        let place = place ?? route?.first
        let middle = place ?? hike?.lines.first?.first ?? walked.first?.first ?? Coordinate(latitude: 0, longitude: 0)
        let narrow = cos(middle.latitude * .pi / 180)
        func lines(_ lines: [[Coordinate]]) -> Lines {
            Lines(lines.map { $0.map { Self.point($0, from: middle, narrow) } })
        }
        (self.hike, self.middle, self.narrow, hasNoTrail) = (hike, middle, narrow, hike?.hasNoTrail ?? false)
        (walk, other, closed) = (lines(drawn.walk), lines(drawn.other), lines(drawn.closed))
        unknown = lines(drawn.unknown)
        (walkDots, otherDots) = (lines(drawn.walkDots), lines(drawn.otherDots))
        quietWalk = (lines(hike?.byLand(drawn.walk).rest ?? []), walkDots)
        box =
            route.map { lines([$0]).box } ?? walk.box.union(other.box).union(otherDots.box).union(closed.box)
    }

    private static let metre = 180 / (.pi * 6_371_000.0)

    /// As on the flat map of the world (`WorldPoint`), so that the lines fit the full map however far they go.
    private static func point(_ place: Coordinate, from middle: Coordinate, _ narrow: Double) -> CGPoint {
        let across = 360 * narrow / metre
        let (place, middle) = (WorldPoint(place), WorldPoint(middle))
        return CGPoint(x: (place.x - middle.x) * across, y: (place.y - middle.y) * across)
    }

    /// From meters to the points of the full map.
    func view(in camera: MapCamera, _ size: CGSize) -> CGAffineTransform {
        let place = camera.point(WorldPoint(middle), in: size)
        let scale = camera.world / (360 * narrow / Self.metre)
        return CGAffineTransform(translationX: place.x, y: place.y).scaledBy(x: scale, y: scale)
    }

    /// Meters east and south of the middle.
    func point(_ place: Coordinate) -> CGPoint { Self.point(place, from: middle, narrow) }

    func lines(_ lines: [[Coordinate]]) -> Lines { Lines(lines.map { $0.map(point) }) }

    /// Where these lines, which are on the trails of the hike, are on land that may be private.
    func dots(_ lines: [[Coordinate]]) -> Lines { self.lines(hike?.byLand(lines).mayBePrivate ?? []) }

    /// Where the hiker walked grows by a place a second, so only what is new is worked out, and only every few meters.
    func lines(_ walked: [[Coordinate]], thinned: Bool) -> Lines {
        let isLonger =
            walked.count >= thin.counts.count && zip(walked, thin.counts).allSatisfy { $0.count >= $1 }
        if !isLonger { thin = ([], []) }
        for (i, line) in walked.enumerated() {
            if i == thin.lines.count {
                thin.lines.append([])
                thin.counts.append(0)
            }
            for place in line[thin.counts[i]...] {
                let next = point(place)
                if let last = thin.lines[i].last, hypot(next.x - last.x, next.y - last.y) < 4 { continue }
                thin.lines[i].append(next)
            }
            thin.counts[i] = line.count
        }
        // Up to where the hiker is now.
        return Lines(zip(thin.lines, walked).map { line, places in line + (places.last.map { [point($0)] } ?? []) })
    }

    func box(of walked: [[Coordinate]]) -> CGRect { Lines.box(walked.joined().map(point)) }
}
