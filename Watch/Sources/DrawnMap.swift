import SwiftUI
import Synchronization
import TrailKit

/// The map of the watch, drawn from the lines alone. In DESIGN.md's dark colors, with lines 1.3 times as wide.
struct DrawnMap: View {
    struct Me: Equatable {
        var place: Coordinate
        /// Degrees true. Nil when the watch doesn't know.
        var facing: Double?
        /// The last one it knew. A map around the hiker stays turned that way: with north up all of a sudden, the arrow of a turn would
        /// point elsewhere than the line.
        var lastFacing: Double?
        /// Which way is up on a map around the hiker. North only while there has never been a direction.
        var up: Double { facing ?? lastFacing ?? 0 }
        /// Only where the hiker was when they were last seen.
        var isOld = false
    }

    /// What part of it is on the screen.
    enum Sight: Equatable {
        /// Everything, as large as it fits.
        case whole
        /// Around the hiker, with so many points for each meter. `height` is where on the screen they are, from 0, the top, to 1.
        case around(scale: Double, height: Double)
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

    /// How much wider the lines are than on the phone.
    private var wide: Double { (mood == .dimmed ? 0.75 : 1.3) * share }

    var body: some View {
        Canvas { context, size in
            if mood == .bright { return draw(in: context, size) }
            // Darker as one picture, so that no line shows through another.
            var context = context
            context.opacity = 0.55
            context.drawLayer { draw(in: $0, size) }
        }
        .background(mood == .dimmed ? .black : Color(hex: Shade.land.dark))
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
        stroke(ground.other, .other, in: context)
        stroke(ground.otherDots, .otherDots, in: context)
        stroke(ground.unknown, .unknown, in: context)
        // On a walk to follow only what is still to come looks like it.
        if ahead == nil {
            stroke(ground.walk, .walk, in: context)
        } else {
            stroke(ground.quietWalk.rest, .other, in: context)
            stroke(ground.quietWalk.dots, .otherDots, in: context)
        }
        stroke(ground.lines(walked, thinned: true), .walked, in: context)
        if let ahead { stroke(ground.lines(ahead), .walk, in: context) }
        stroke(ahead.map(ground.dots) ?? ground.walkDots, .walkDots, in: context)
        // Whoever goes back is led along it, closed or not.
        stroke(ground.lines([back]), .back, in: context)
        stroke(ground.closed, .closed, in: context)
        stroke(ground.lines(closedByOthers), .closed, in: context)
        drawSigns(in: context, view, size)
        if let start {
            let dot = MapMarks.start(at: ground.point(start).applying(view))
            context.stroke(dot, with: .color(Color(hex: Shade.mapEdge.dark)), lineWidth: 5)
            context.fill(dot, with: .color(.ink))
        }
        drawWayToTrail(in: context, view)
        guard let me else { return }
        // Up on the screen can already be the way the hiker faces.
        let isTurned = if case .around = sight { true } else { false }
        Self.draw(me, at: ground.point(me.place).applying(view), isTurned: isTurned, share: share, in: context)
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
        case (.around(let scale, let height), let me?): return around(me, scale, height: height, turn: me.up)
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

    /// After the hike the map is as large as the way the hiker went.
    var isOver = false

    /// The `closed` sign, once where several would cover each other.
    private func drawSigns(in context: GraphicsContext, _ view: CGAffineTransform, _ size: CGSize) {
        for middle in MapMarks.apart(ground.closed.middles(in: view, size: size)) {
            let sign = MapMarks.closed(at: middle)
            context.stroke(sign.ground, with: .color(Color(hex: Shade.mapEdge.dark)), lineWidth: 4)
            context.fill(sign.ground, with: .color(.stop))
            context.fill(Path(sign.bar), with: .color(Color(hex: Shade.mapEdge.dark)))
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

    /// - Parameter isTurned: The map is, so that the way the hiker faces is up. Else north is.
    static func draw(
        _ me: Me, at place: CGPoint, isTurned: Bool = false, share: Double = 1, in context: GraphicsContext
    ) {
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
        if !isTurned { here.rotate(by: .degrees(facing)) }
        here.draw(Image("you"), in: CGRect(x: -20, y: -20, width: 40, height: 40))
    }
}

/// The lines of a hike in meters, worked out once: a map that moves with the hiker only looks at them from elsewhere.
final class MapGround: Sendable {
    /// Lines in short pieces, so that only those on the screen are drawn.
    struct Lines: Sendable {
        /// `start` is how far from the beginning of its line it begins, m.
        private var pieces: [(points: [CGPoint], box: CGRect, start: Double)] = []

        init(_ lines: [[CGPoint]]) {
            for line in lines where line.count >= 2 {
                var length = 0.0
                for start in stride(from: 0, to: line.count - 1, by: 40) {
                    // One point of the next, so that there is no gap.
                    let points = Array(line[start...min(start + 40, line.count - 1)])
                    pieces.append((points, Self.box(points), length))
                    length += zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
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

        /// What is on the screen in paths of a few points: Core Graphics takes many times as long for wide lines that are in one
        /// path. `isWhole` ends one only where the line does, for dashes, and `start` says how far from its beginning that is, m.
        func strokes(
            in view: CGAffineTransform, size: CGSize, isWhole: Bool
        ) -> [(path: CGPath, start: Double)] {
            let screen = CGRect(origin: .zero, size: size).insetBy(dx: -12, dy: -12)
            var strokes: [(path: CGMutablePath, start: Double)] = []
            var (last, room) = (CGPoint?.none, 0)
            for piece in pieces where screen.intersects(piece.box.applying(view).insetBy(dx: -1, dy: -1)) {
                let points = Self.fewer(piece.points.map { $0.applying(view) })
                let isNew = piece.points[0] != last
                for (index, (from, to)) in zip(points, points.dropFirst()).enumerated() {
                    if isWhole ? isNew && index == 0 : room <= 0 {
                        strokes.append((CGMutablePath(), piece.start))
                        strokes[strokes.count - 1].path.move(to: from)
                        room = 8
                    } else if isNew, index == 0 {
                        strokes[strokes.count - 1].path.move(to: from)
                    }
                    strokes[strokes.count - 1].path.addLine(to: to)
                    room -= 1
                }
                last = piece.points.last
            }
            return strokes.map { ($0.path, $0.start) }
        }

        /// The same line with only the points that make a difference: no other one is a third of a pixel beside it. From far away
        /// that leaves one in ten, and each takes as long as the next.
        private static func fewer(_ points: [CGPoint]) -> [CGPoint] {
            var fewer = [points[0]]
            var from = 0
            while from < points.count - 1 {
                var to = from + 1
                while to < points.count - 1, isStraight(points[from...to + 1]) { to += 1 }
                fewer.append(points[to])
                from = to
            }
            return fewer
        }

        private static func isStraight(_ points: ArraySlice<CGPoint>) -> Bool {
            let (a, b) = (points[points.startIndex], points[points.endIndex - 1])
            let (dx, dy) = (b.x - a.x, b.y - a.y)
            let square = dx * dx + dy * dy
            return points.dropFirst().dropLast().allSatisfy {
                let (x, y) = ($0.x - a.x, $0.y - a.y)
                // From the nearest place between the two. A way there and back ends where it began, and then that is the place.
                let share = square > 0 ? min(max((x * dx + y * dy) / square, 0), 1) : 0
                let (besideX, besideY) = (x - share * dx, y - share * dy)
                return besideX * besideX + besideY * besideY <= 0.15 * 0.15
            }
        }

        /// Whether some of it is on the screen, but not all of that within a frame.
        func isThere(in view: CGAffineTransform, size: CGSize, outside frame: CGRect) -> Bool {
            let screen = CGRect(origin: .zero, size: size)
            return pieces.contains {
                let box = $0.box.applying(view).insetBy(dx: -4, dy: -4)
                return screen.intersects(box) && !frame.contains(box.intersection(screen))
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
    /// Kept for as long as the walk only grows. The hike screen and the full map can both ask for it.
    private let thin = Mutex<(counts: [Int], lines: [[CGPoint]])>(([], []))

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
        let lines = thin.withLock { thin in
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
            return thin.lines
        }
        // Up to where the hiker is now.
        return Lines(zip(lines, walked).map { line, places in line + (places.last.map { [point($0)] } ?? []) })
    }

    func box(of walked: [[Coordinate]]) -> CGRect { Lines.box(walked.joined().map(point)) }
}
