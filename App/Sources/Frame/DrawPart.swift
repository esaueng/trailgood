import MapLibre
import TrailKit
import UIKit

/// The hiker's own routes, under their list.
final class RoutesPart: MapPart {
    private var sources: (lines: MLNShapeSource, dots: MLNShapeSource)?
    private var drawn: (lines: [[Coordinate]], dots: [[Coordinate]]) = ([], [])

    func add(to style: MapLayers) {
        let sources = (lines: style.source("routes"), dots: style.source("routes-dots"))
        for layer in MapLook.layers("routes", sources.lines, .walk, dark: style.isDark)
            + MapLook.layers("routes-dots", sources.dots, .walkDots, dark: style.isDark)
        { style.addUnderNames(layer) }
        self.sources = sources
        draw()
    }

    func draw(_ scene: MapScene) {
        guard drawn != (scene.routes, scene.routeDots) else { return }
        drawn = (scene.routes, scene.routeDots)
        draw()
    }

    private func draw() {
        sources?.lines.shape = MapLook.shape(drawn.lines)
        sources?.dots.shape = MapLook.shape(drawn.dots)
    }
}

/// The route that is being drawn: a ring at every place that was tapped, and the way between them. What can't be walked is
/// marked before anyone taps it.
final class DrawPart: MapPart {
    private var sources: [String: MLNShapeSource] = [:]
    private var drawn: MapScene.Drawing?
    /// Draws what a tap has added, from where the route had got to.
    private var pen: Pen?

    func add(to style: MapLayers) {
        let isDark = style.isDark
        sources = [:]
        func source(_ id: String) -> MLNShapeSource {
            let source = style.source("draw-\(id)")
            sources[id] = source
            return source
        }
        for (id, look) in [("line", MapLook.Line.walk), ("dots", .walkDots), ("closed", .closed)] {
            for layer in MapLook.layers("draw-\(id)", source(id), look, dark: isDark) { style.addUnderNames(layer) }
        }
        style.style.setImage(MapLook.closedSign(dark: isDark), forName: "closed-sign")
        style.add(MapLook.symbols("draw-closed-signs", source("middles"), image: "closed-sign"))
        style.style.setImage(MapLook.parkingSign, forName: "parking-sign")
        let parking = MapLook.symbols("draw-parking-signs", source("parking"), image: "parking-sign")
        // Before that they would cover the dots of the trails.
        parking.minimumZoomLevel = 11.5
        style.add(parking)
        style.add(MapLook.mark("draw-tapped", source("tapped"), radius: 4, dark: isDark))
        style.add(MapLook.mark("draw-end", source("end"), radius: 7, dark: isDark))
        let start = source("start")
        style.add(MapLook.mark("draw-start", start, radius: 9, dark: isDark))
        style.add(MapLook.words("draw-start-word", start, "Start", dark: isDark))
        let now = drawn
        drawn = nil
        draw(now)
    }

    func draw(_ scene: MapScene) { draw(scene.drawing) }

    private func draw(_ drawing: MapScene.Drawing?) {
        guard !sources.isEmpty else { return drawn = drawing }
        guard drawn != drawing else { return }
        let (old, new) = (drawn ?? .init(), drawing ?? .init())
        drawn = drawing
        if old.reading != new.reading {
            let closed = new.network?.closed ?? []
            sources["closed"]?.shape = MapLook.shape(closed)
            sources["middles"]?.shape = MapLook.points(closed.filter { !$0.isEmpty }.map { $0[$0.count / 2] })
            sources["parking"]?.shape = MapLook.points(new.network?.hikes.flatMap(\.parking).map(\.coordinate) ?? [])
        }
        if old.line != new.line || old.dots != new.dots { drawLine(from: old.line, to: new.line, dots: new.dots) }
        let stops = new.stops
        sources["start"]?.shape = MapLook.points(Array(stops.prefix(1)))
        // Back at the start there is no other end.
        let end = stops.count > 1 && stops.first != stops.last ? stops.last : nil
        sources["end"]?.shape = MapLook.points([end].compactMap(\.self))
        sources["tapped"]?.shape = MapLook.points(stops.dropFirst().dropLast() + [new.waiting].compactMap(\.self))
    }

    private func drawLine(from old: [Coordinate], to new: [Coordinate], dots: [[Coordinate]]) {
        // Not with the source as it is now: once the pen is done, the map can have a new style with another one.
        let drawDots: () -> Void = { [weak self] in self?.sources["dots"]?.shape = MapLook.shape(dots) }
        pen?.stop()
        pen = nil
        // The last point of the old one can lie in the middle of a line now.
        let same = max(old.count - 1, 0)
        guard new.count > old.count, new.prefix(same) == old.prefix(same), !UIAccessibility.isReduceMotionEnabled else {
            sources["line"]?.shape = MapLook.shape([new])
            return drawDots()
        }
        // The dots there already stay. New ones come once their line is there.
        pen = Pen([new], from: Double(old.count) / Double(new.count), done: drawDots) { [weak self] in
            self?.sources["line"]?.shape = MapLook.shape($0)
        }
    }
}
