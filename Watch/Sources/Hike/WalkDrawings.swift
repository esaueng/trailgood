import SwiftUI
import TrailKit

/// The walk along the edge of the screen, clockwise from the top: behind the hiker, ahead, and closed.
struct RingView: View, Equatable {
    /// What it shows.
    enum Shown: Equatable {
        case walk(WalkLine, WalkLine.Way)
        /// There is no walk to show. `turn` is where the way back leads, degrees, when that is known.
        case toward(turn: Double?)
        /// All around in one color, while something is wrong.
        case warning(Color)
    }

    let shown: Shown
    var mood = WalkLine.Piece.Kind.Mood.bright
    /// Whether anybody knows where the hiker is now.
    var isHere = true
    @Environment(\.screen) private var screen

    static nonisolated func == (a: RingView, b: RingView) -> Bool {
        a.shown == b.shown && a.mood == b.mood && a.isHere == b.isHere
    }

    /// Points. So short a piece can still be seen as one of its own.
    private static let leastClosed = 18.0

    var body: some View {
        let ring = screen.ring
        Canvas { context, _ in
            let wide = mood == .dimmed ? 4 : screen.ringWidth
            func path(_ from: Double, _ to: Double) -> Path {
                Path { $0.addLines(ring.points(from: from, to: to).map { CGPoint(x: $0.x, y: $0.y) }) }
            }
            func stroke(_ from: Double, _ to: Double, _ color: Color, dash: [CGFloat] = []) {
                context.stroke(
                    path(from, to), with: .color(color),
                    style: StrokeStyle(lineWidth: wide, lineCap: .butt, lineJoin: .round, dash: dash))
            }
            // The map ends under it.
            context.stroke(path(0, 1), with: .color(.black), lineWidth: 2 * screen.inset + 1)
            switch shown {
            case .walk(let line, let way):
                for piece in line.pieces(going: way, leastClosed: Self.leastClosed / ring.length) {
                    // With gaps, as on the map: nobody has to tell red from green.
                    if piece.kind == .closed { stroke(piece.from, piece.to, .black) }
                    stroke(
                        piece.from, piece.to, piece.kind.color(mood),
                        dash: piece.kind == .closed ? Self.dash(over: (piece.to - piece.from) * ring.length) : [])
                }
                dot(in: context, ring.point(at: 0), screen.between(3.6, 4.2), .ink, edge: .black)
                if let here = line.here, isHere {
                    dot(
                        in: context, ring.point(at: here), screen.between(4.8, 5.6), HereDot.color(mood),
                        edge: HereDot.edge(mood))
                }
            case .toward(let turn):
                stroke(0, 1, Color(hex: mood == .dimmed ? 0x1C2A2D : 0x2B3B3F))
                if let turn {
                    let place = ring.place(toward: turn)
                    stroke(place - 0.045, place + 0.045, WalkLine.Piece.Kind.back.color(mood))
                }
            case .warning(let color): stroke(0, 1, color)
            }
        }
        .ignoresSafeArea()
        // It lies over what can be tapped.
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Begins and ends with a dash, however long the piece is.
    private static func dash(over length: Double) -> [CGFloat] {
        let (on, off) = (7.0, 4.0)
        let count = max(((length + off) / (on + off)).rounded(), 2)
        let scale = length / (count * (on + off) - off)
        return [on * scale, off * scale]
    }

    private func dot(
        in context: GraphicsContext, _ place: RingShape.Point, _ radius: Double, _ color: Color, edge: Color
    ) {
        let dot = Path(
            ellipseIn: CGRect(x: place.x - radius, y: place.y - radius, width: 2 * radius, height: 2 * radius))
        context.fill(dot, with: .color(color))
        context.stroke(dot, with: .color(edge), lineWidth: 2.5)
    }
}

/// The hiker on the ring and on the climb.
enum HereDot {
    static func color(_ mood: WalkLine.Piece.Kind.Mood) -> Color { Color(hex: mood == .dimmed ? 0x4C6A99 : 0x1F62D0) }
    static func edge(_ mood: WalkLine.Piece.Kind.Mood) -> Color { mood == .dimmed ? Color(hex: 0x9AA8AA) : .white }
}

/// The heights of the walk, in the colors of the ring.
struct HillView: View, Equatable {
    let hill: HillShape
    let line: WalkLine
    var way = WalkLine.Way.onward
    var mood = WalkLine.Piece.Kind.Mood.bright
    var isHere = true

    var body: some View {
        Canvas { context, size in
            let wide = mood == .dimmed ? 2.5 : 3.5
            func point(_ place: HillShape.Point) -> CGPoint {
                CGPoint(
                    x: Self.side + place.along * (size.width - 2 * Self.side),
                    y: size.height - 3 - place.height * (size.height - 13))
            }
            for piece in line.pieces(going: way, leastClosed: 10 / size.width) {
                let points = hill.part(from: piece.from, to: piece.to).map(point)
                guard let first = points.first, let last = points.last else { continue }
                let color = piece.kind.color(mood)
                if mood != .dimmed {
                    let ground = Path { path in
                        path.move(to: CGPoint(x: first.x, y: size.height))
                        for point in points { path.addLine(to: point) }
                        path.addLine(to: CGPoint(x: last.x, y: size.height))
                    }
                    context.fill(ground, with: .color(color.opacity(0.26)))
                }
                context.stroke(
                    Path { $0.addLines(points) }, with: .color(color),
                    style: StrokeStyle(lineWidth: wide, lineJoin: .round, dash: piece.kind == .closed ? [4, 3] : []))
            }
            guard isHere, let here = line.here else { return }
            let place = point(.init(along: here, height: hill.height(at: here)))
            let dot = Path(ellipseIn: CGRect(x: place.x - 6, y: place.y - 6, width: 12, height: 12))
            context.fill(dot, with: .color(HereDot.color(mood)))
            context.stroke(dot, with: .color(HereDot.edge(mood)), lineWidth: 2.5)
        }
        .accessibilityHidden(true)
    }

    /// Room for the dot at both ends.
    private nonisolated static let side = 14.0
}

/// The walk as a straight bar, where nobody knows its heights.
struct WayBar: View, Equatable {
    let line: WalkLine
    var way = WalkLine.Way.onward
    var mood = WalkLine.Piece.Kind.Mood.bright
    var isHere = true

    var body: some View {
        Canvas { context, size in
            let (y, left, long) = (size.height / 2, 7.0, size.width - 14)
            func path(_ from: Double, _ to: Double) -> Path {
                Path { path in
                    path.move(to: CGPoint(x: left + from * long, y: y))
                    path.addLine(to: CGPoint(x: left + to * long, y: y))
                }
            }
            let wide = mood == .dimmed ? 5.0 : 9
            for piece in line.pieces(going: way, leastClosed: 14 / long) {
                context.stroke(
                    path(piece.from, piece.to), with: .color(piece.kind.color(mood)),
                    style: StrokeStyle(lineWidth: wide, dash: piece.kind == .closed ? [6, 3] : []))
            }
            guard isHere, let here = line.here else { return }
            let dot = Path(ellipseIn: CGRect(x: left + here * long - 7, y: y - 7, width: 14, height: 14))
            context.fill(dot, with: .color(HereDot.color(mood)))
            context.stroke(dot, with: .color(HereDot.edge(mood)), lineWidth: 2.5)
        }
        .frame(height: 20)
        .padding(.horizontal, 14)
        .accessibilityHidden(true)
    }
}
