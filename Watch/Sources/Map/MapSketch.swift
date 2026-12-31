import CoreGraphics
import SwiftUI
import TrailKit

/// What lies over the full map and moves with it, but for the hiker: the hike under way, or a trail that was tapped. It is drawn
/// into a picture, with Core Graphics alone, so on any thread.
struct MapSketch: Sendable {
    /// The number of the one whose closures are on it.
    let edition: Int
    let ground: MapGround
    /// It isn't known to be from the trails that are on the map, so something can be closed on it that isn't there.
    var knowsMore = false
    /// The trail stands out from all others on the map.
    var isPicked = false
    /// Closed too, but only another trail on the same path says so.
    var closedByOthers: [[Coordinate]] = []
    var walked: [[Coordinate]] = []
    /// The way back, when it is to be seen.
    var back: [Coordinate] = []
    /// What is still to come of a walk to follow. Nil when there is none.
    var ahead: [[Coordinate]]?
    /// What the map has in red around the hike. It is drawn as there, over the lines of the hike.
    var closures: ClosuresAround?
    /// Straight to the trail, for a hiker who is off it and may go there.
    var toTrail: [Coordinate] = []
    /// Where the hike began, to be marked.
    var start: Coordinate?

    /// How much wider the lines are than on the phone. From far away the full map needs thinner ones.
    private static func wide(at zoom: Double) -> Double { 1.3 * MapPainter.mix(zoom, (8, 0.5), (13, 1)) }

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

    // MARK: Another one

    /// Whether nothing is wrong on this one while a new one is drawn: it knows of the same closures, and is of the same trail.
    func isRight(for new: MapSketch) -> Bool {
        guard edition == new.edition, ground.hike?.id == new.ground.hike?.id, isPicked == new.isPicked else {
            return false
        }
        // A trail that was tapped is only drawn when all that is closed on it is known.
        if isPicked || ground === new.ground { return closures?.question == new.closures?.question }
        return closures?.question == new.closures?.question
            && ground.hike?.access.status == new.ground.hike?.access.status
            && ground.hike?.lines(.closed) == new.ground.hike?.lines(.closed)
    }

    /// Whether it says something else than an older one, or the hiker is 30 m on. With the wrist down nothing else is drawn.
    func isNews(after old: MapSketch) -> Bool {
        guard old.isRight(for: self), old.ground === ground, old.back.isEmpty == back.isEmpty,
            old.toTrail.isEmpty == toTrail.isEmpty, (old.closures?.exact == nil) == (closures?.exact == nil)
        else { return true }
        guard let last = walked.last?.last, let before = old.walked.last?.last else {
            return walked.isEmpty != old.walked.isEmpty
        }
        return last.distance(to: before) >= 30
    }
}

extension MapSketch: Equatable {
    static func == (a: MapSketch, b: MapSketch) -> Bool {
        a.edition == b.edition && a.ground === b.ground && a.isPicked == b.isPicked && a.knowsMore == b.knowsMore
            && a.start == b.start
            && a.closures?.question == b.closures?.question
            && (a.closures?.exact == nil) == (b.closures?.exact == nil) && a.toTrail == b.toTrail && a.back == b.back
            && a.closedByOthers == b.closedByOthers && a.ahead == b.ahead && a.walked == b.walked
    }
}

// MARK: Drawing it

extension MapPainter {
    /// - Parameters:
    ///   - size: Of the screen, points. In the middle of the picture is what is on it.
    ///   - margin: So much around the screen is on the picture too, whole points.
    func picture(of sketch: MapSketch, at camera: MapCamera, _ size: CGSize, margin: Double) -> CGImage? {
        #if DEBUG
            MapTally.count(pthread_main_np() == 0 ? .lines : .linesOnMain)
        #endif
        let whole = CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin)
        let (width, height) = (Int((whole.width * scale).rounded()), Int((whole.height * scale).rounded()))
        guard width > 0, height > 0, width <= 1024, height <= 1024,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // In points from the top, as the map counts.
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: scale, y: -scale)
        sketch.draw(at: camera, whole, screen: CGRect(origin: CGPoint(x: margin, y: margin), size: size), in: context)
        return context.makeImage()
    }
}

extension MapSketch {
    fileprivate func draw(at camera: MapCamera, _ size: CGSize, screen: CGRect, in context: CGContext) {
        let view = ground.view(in: camera, size)
        let wide = Self.wide(at: camera.zoom)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        func stroke(
            _ lines: MapGround.Lines, _ color: Shade, _ width: Double, dash: [Double] = []
        ) {
            context.setStrokeColor(MapPainter.color(color.dark))
            context.setLineWidth(width * wide)
            context.setLineDash(phase: 0, lengths: [])
            for part in lines.strokes(in: view, size: size, isWhole: !dash.isEmpty) {
                guard !dash.isEmpty else {
                    context.addPath(part.path)
                    context.strokePath()
                    continue
                }
                // From where the line begins, so that no dash moves when the next picture shows another part of it.
                let dashes = part.path.copy(dashingWithPhase: part.start * abs(view.a), lengths: dash.map { $0 * wide })
                // One after the other, as that takes less long.
                dashes.applyWithBlock { element in
                    let (kind, points) = (element.pointee.type, element.pointee.points)
                    if kind == .moveToPoint {
                        context.strokePath()
                        context.move(to: points[0])
                    } else if kind == .addLineToPoint {
                        context.addLine(to: points[0])
                    }
                }
                context.strokePath()
            }
        }
        func stroke(_ lines: MapGround.Lines, _ line: MapLine) {
            if line.edge > 0 { stroke(lines, line.edgeColor, line.edge) }
            stroke(lines, line.color, line.width, dash: line.dots.map { [0.01, $0] } ?? line.dash)
        }

        if isPicked {
            // Under all lines of it, also where nothing of it looks like a way to follow.
            for lines in [ground.walk, ground.other, ground.otherDots, ground.closed] { stroke(lines, .ink, 13) }
            // Of a hike under way the full map has them already.
            stroke(ground.other, .other)
            stroke(ground.otherDots, .otherDots)
        }
        stroke(ground.unknown, .unknown)
        // On a walk to follow only what is still to come looks like it.
        if ahead == nil { stroke(ground.walk, .walk) }
        stroke(ground.lines(walked, thinned: true), .walked)
        if let ahead { stroke(ground.lines(ahead), .walk) }
        stroke(ahead.map(ground.dots) ?? ground.walkDots, .walkDots)

        let closures = closuresInSight(camera, size, wide)
        if let closures, camera.zoom >= MapPainter.dashes {
            // Beside the red nothing is left that looks like a way to follow. It covers only the lines of the hike, which are all
            // that is on the picture yet, and no open trail of the map beside a closed one. From farther out nobody can tell
            // a closed trail from an open one beside it, so there the way stays under the red.
            context.saveGState()
            context.setBlendMode(.sourceAtop)
            MapPainter(scale: 1).cover(
                closures.trails, camera.zoom, width: closures.width, closures.frame, in: context)
            context.restoreGState()
        }
        // Whoever goes back is led along it, closed or not, so it stays in sight on both sides of the red.
        stroke(ground.lines([back]), .back)
        if let closures {
            context.saveGState()
            // In points, as the picture has its own pixels.
            MapPainter(scale: 1).draw(closures.trails, camera.zoom, closures.frame, in: context)
            context.restoreGState()
        }
        stroke(ground.closed, .closed)
        stroke(ground.lines(closedByOthers), .closed)
        drawSigns(view, size, screen: screen, in: context)
        if let start {
            fill(MapMarks.start(at: ground.point(start).applying(view)), .ink, edge: 5, in: context)
        }
        if toTrail.count == 2 {
            let ends = toTrail.map { ground.point($0).applying(view) }
            for (color, width, dash) in [(Shade.mapEdge, 8.0, [CGFloat]()), (.ink, 4.5, [0.1, 9])] {
                context.setStrokeColor(MapPainter.color(color.dark))
                context.setLineWidth(width)
                context.setLineDash(phase: 0, lengths: dash)
                context.strokeLineSegments(between: ends)
            }
        }
    }

    /// What the full map has in red around the hike at this zoom, where on it the picture is, and how wide the green line of the
    /// hike can be around the red one. Not more, as beside it can be an open way.
    private func closuresInSight(
        _ camera: MapCamera, _ size: CGSize, _ wide: Double
    ) -> (trails: MapTrails, frame: CGRect, width: Double)? {
        guard let closures else { return nil }
        let trails =
            camera.zoom < MapPainter.dashes
            ? closures.fromAfar : camera.zoom < MapStudio.exact ? closures.near : closures.exact ?? closures.near
        guard !trails.lines.isEmpty else { return nil }
        let corner = CGPoint(
            x: camera.middle.x * camera.world - size.width / 2, y: camera.middle.y * camera.world - size.height / 2)
        // The same way can be up to 10 m beside this one: as an outline, and with the points that the iPhone has.
        let width = MapLine.walk.width * wide + 2 * 10 / camera.metres + 0.5
        return (trails, CGRect(origin: corner, size: size), width)
    }

    /// The `closed` sign, once where several would cover each other. Those on the screen come first: none of them is missing for
    /// one beside it that nobody sees.
    private func drawSigns(_ view: CGAffineTransform, _ size: CGSize, screen: CGRect, in context: CGContext) {
        let middles = ground.closed.middles(in: view, size: size)
        for middle in MapMarks.apart(middles.filter(screen.contains) + middles.filter { !screen.contains($0) }) {
            let sign = MapMarks.closed(at: middle)
            fill(sign.ground, .stop, edge: 4, in: context)
            context.setFillColor(MapPainter.color(Shade.mapEdge.dark))
            context.fill(sign.bar)
        }
    }

    private func fill(_ path: Path, _ color: Shade, edge: Double, in context: CGContext) {
        context.setStrokeColor(MapPainter.color(Shade.mapEdge.dark))
        context.setLineWidth(edge)
        context.setLineDash(phase: 0, lengths: [])
        context.setLineJoin(.miter)
        context.addPath(path.cgPath)
        context.strokePath()
        context.setLineJoin(.round)
        context.setFillColor(MapPainter.color(color.dark))
        context.addPath(path.cgPath)
        context.fillPath()
    }
}

/// Signs on a map, by where they are.
enum MapMarks {
    static func start(at place: CGPoint) -> Path {
        Path(ellipseIn: CGRect(x: place.x - 6, y: place.y - 6, width: 12, height: 12))
    }

    private static let across = 24.0

    static func closed(at middle: CGPoint) -> (ground: Path, bar: CGRect) {
        let sign = Path { path in
            path.addLines(
                (0..<8).map { corner in
                    let turn = (Double(corner) + 0.5) * .pi / 4
                    return CGPoint(x: middle.x + across / 2 * cos(turn), y: middle.y + across / 2 * sin(turn))
                })
            path.closeSubpath()
        }
        let bar = CGRect(
            x: middle.x - across * 0.267, y: middle.y - across * 0.075, width: across * 0.533, height: across * 0.15)
        return (sign, bar)
    }

    /// Without those that would cover one before them.
    static func apart(_ middles: [CGPoint]) -> [CGPoint] {
        var drawn: [CGPoint] = []
        for middle in middles
        where drawn.allSatisfy({ hypot($0.x - middle.x, $0.y - middle.y) > across * 1.5 }) { drawn.append(middle) }
        return drawn
    }
}
