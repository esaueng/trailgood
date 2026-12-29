import SwiftUI
import TrailKit

/// The map of the watch, drawn from the lines alone. In DESIGN.md's dark colors, with lines 1.3 times as wide.
struct DrawnMap: View {
    struct Me: Equatable {
        var place: Coordinate
        /// Degrees true. Nil when the watch doesn't know.
        var facing: Double?
    }

    let ground: MapGround
    var walked: [[Coordinate]] = []
    /// The way back, when it is to be seen.
    var back: [Coordinate] = []
    /// What is still to come of a walk to follow. Nil when there is none.
    var ahead: [[Coordinate]]?
    var me: Me?
    /// All of it, or only what is around the hiker.
    var isWhole = true

    /// How much wider the lines are than on the phone.
    private nonisolated static let wide = 1.3
    /// Points for each meter around the hiker: about 270 m across the small watch.
    private nonisolated static let close = 0.6

    var body: some View {
        Canvas { context, size in
            let view = view(size)
            func stroke(_ lines: MapGround.Lines, _ line: MapLine) {
                let path = lines.path(in: view, size: size)
                guard !path.isEmpty else { return }
                if line.edge > 0 {
                    let style = StrokeStyle(lineWidth: line.edge * Self.wide, lineCap: .round, lineJoin: .round)
                    context.stroke(path, with: .color(Color(hex: line.edgeColor.dark)), style: style)
                }
                let dash = line.dots.map { [0, $0] } ?? line.dash
                context.stroke(
                    path, with: .color(Color(hex: line.color.dark)),
                    style: StrokeStyle(
                        lineWidth: line.width * Self.wide, lineCap: .round, lineJoin: .round,
                        dash: dash.map { $0 * Self.wide }))
            }
            stroke(ground.other, .other)
            stroke(ground.otherDots, .otherDots)
            stroke(ground.unknown, .unknown)
            // On a walk to follow only what is still to come looks like it.
            if ahead == nil {
                stroke(ground.walk, .walk)
            } else {
                stroke(ground.quietWalk.rest, .other)
                stroke(ground.quietWalk.dots, .otherDots)
            }
            stroke(ground.lines(walked, thinned: true), .walked)
            if let ahead { stroke(ground.lines(ahead), .walk) }
            stroke(ahead.map(ground.dots) ?? ground.walkDots, .walkDots)
            stroke(ground.lines([back]), .back)
            stroke(ground.closed, .closed)
            drawSigns(in: context, view, size)
            drawMe(in: context, view)
        }
        .background(Color(hex: Shade.land.dark))
    }

    /// From meters east and south to points on the screen.
    private func view(_ size: CGSize) -> CGAffineTransform {
        if !isWhole, let me {
            let place = ground.point(me.place)
            // Up is the way the hiker walks, and a little more is seen of what is ahead.
            return CGAffineTransform(translationX: size.width / 2, y: size.height * 0.6)
                .scaledBy(x: Self.close, y: Self.close)
                .rotated(by: -(me.facing ?? 0) * .pi / 180)
                .translatedBy(x: -place.x, y: -place.y)
        }
        let box = walked.isEmpty || !isOver && !ground.hasNoTrail ? ground.box : ground.box(of: walked)
        let margin = 18.0
        let scale = min(
            (size.width - 2 * margin) / max(box.width, 1), (size.height - 2 * margin) / max(box.height, 1), 1.5)
        return CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .scaledBy(x: scale, y: scale).translatedBy(x: -box.midX, y: -box.midY)
    }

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

    private func drawMe(in context: GraphicsContext, _ view: CGAffineTransform) {
        guard let me else { return }
        let place = ground.point(me.place).applying(view)
        guard let facing = me.facing else {
            let dot = Path(ellipseIn: CGRect(x: place.x - 9, y: place.y - 9, width: 18, height: 18))
            context.stroke(dot, with: .color(.white), lineWidth: 6)
            return context.fill(dot, with: .color(Color(hex: Shade.you.light)))
        }
        var here = context
        here.translateBy(x: place.x, y: place.y)
        // Up on the screen is already the way the hiker faces, but not on the whole map.
        if isWhole { here.rotate(by: .degrees(facing)) }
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
                    for point in piece.points.dropFirst() { path.addLine(to: point.applying(view)) }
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
    private let hike: Hike?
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

    private static func point(_ place: Coordinate, from middle: Coordinate, _ narrow: Double) -> CGPoint {
        CGPoint(
            x: (place.longitude - middle.longitude) * narrow / metre, y: (middle.latitude - place.latitude) / metre)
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
