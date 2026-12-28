import MapLibre
import TrailKit
import UIKit

/// How the regions look on the map of the state.
struct RegionLooks: Equatable {
    struct Look: Equatable {
        /// Its map is on this iPhone.
        var isHere = false
        /// How much of it has come, 0 to 1. Nil when none is on its way.
        var share: Double?
        /// How large it is, or how much of it has come.
        var text = ""
    }

    var looks: [Region.ID: Look] = [:]
    var picked: Region.ID?
}

/// The regions of the state: filled with a tick when the map is on this iPhone, and outlined with its size when not. They
/// have no names, as there is no room for 13 of them.
final class RegionsPart: MapPart {
    private var areas: MLNShapeSource?
    private var signs: MLNShapeSource?
    private var layers: [MLNStyleLayer] = []
    private var drawn: RegionLooks?

    func add(to style: MapLayers) {
        let isDark = style.isDark
        let (areas, signs) = (style.source("regions"), style.source("region-signs"))
        (self.areas, self.signs) = (areas, signs)
        let color = NSExpression(forConstantValue: UIColor.lake.side(dark: isDark))

        let fill = MLNFillStyleLayer(identifier: "region-fill", source: areas)
        fill.fillColor = color
        fill.fillOpacity = NSExpression(forKeyPath: "fill")
        fill.fillAntialiased = NSExpression(forConstantValue: false)

        func border(_ id: String, _ width: Double, _ rule: String?) -> MLNLineStyleLayer {
            let line = MLNLineStyleLayer(identifier: id, source: areas)
            line.lineColor = color
            line.lineWidth = NSExpression(forConstantValue: width)
            line.lineJoin = NSExpression(forConstantValue: "round")
            line.predicate = rule.map { NSPredicate(format: $0) }
            return line
        }
        let borders = [border("region-borders", 1.5, nil), border("region-picked", 4, "picked == YES")]
        for layer in [fill] + borders { style.addUnderNames(layer) }

        style.style.setImage(Self.tick(dark: isDark), forName: "region-tick")
        let ticks = MapLook.symbols("region-ticks", signs, image: "region-tick")
        ticks.predicate = NSPredicate(format: "isHere == YES AND text == ''")
        ticks.iconAllowsOverlap = NSExpression(forConstantValue: true)
        let texts = MapLook.words("region-texts", signs, "", dark: isDark)
        texts.text = NSExpression(forKeyPath: "text")
        // The number over its unit, as the smallest regions are no wider than that.
        texts.textFontSize = NSExpression(forConstantValue: 12)
        texts.textLineHeight = NSExpression(forConstantValue: 1)
        texts.textVariableAnchor = nil
        texts.textRadialOffset = nil
        texts.textAllowsOverlap = NSExpression(forConstantValue: true)
        for layer in [ticks, texts] { style.add(layer) }

        layers = [fill] + borders + [ticks, texts]
        let now = drawn
        drawn = nil
        for layer in layers { layer.isVisible = false }
        if let now { draw(now) }
    }

    func draw(_ scene: MapScene) {
        guard scene.regions != drawn else { return }
        if let looks = scene.regions { return draw(looks) }
        drawn = nil
        for layer in layers { layer.isVisible = false }
    }

    private func draw(_ looks: RegionLooks) {
        defer { drawn = looks }
        guard let areas, let signs else { return }
        for layer in layers { layer.isVisible = true }
        let outlines = RegionOutline.all.filter { looks.looks[$0.id] != nil }
        areas.shape = MLNShapeCollectionFeature(
            shapes: outlines.map { outline in
                let look = looks.looks[outline.id] ?? .init()
                let shape = MLNMultiPolygonFeature(
                    polygons: outline.areas.map { MLNPolygon(coordinates: $0.map(\.location), count: UInt($0.count)) })
                shape.attributes = [
                    "picked": outline.id == looks.picked, "fill": look.isHere ? 0.5 : 0.1 + 0.4 * (look.share ?? 0),
                ]
                return shape
            })
        signs.shape = MLNShapeCollectionFeature(
            shapes: outlines.map { outline in
                let look = looks.looks[outline.id] ?? .init()
                let point = MLNPointFeature()
                point.coordinate = outline.middle.location
                point.attributes = ["isHere": look.isHere, "text": look.text.replacing("\u{00A0}", with: "\n")]
                return point
            })
    }

    private static func tick(dark: Bool) -> UIImage {
        let box = CGRect(x: 0, y: 0, width: 26, height: 26)
        return UIGraphicsImageRenderer(size: box.size).image { _ in
            MapLook.edge.side(dark: dark).setFill()
            UIBezierPath(ovalIn: box).fill()
            UIColor.lake.side(dark: dark).setFill()
            UIBezierPath(ovalIn: box.insetBy(dx: 2, dy: 2)).fill()
            let tick = UIBezierPath()
            tick.move(to: CGPoint(x: 7.5, y: 13.5))
            tick.addLine(to: CGPoint(x: 11.5, y: 17.5))
            tick.addLine(to: CGPoint(x: 18.5, y: 9))
            (tick.lineWidth, tick.lineCapStyle, tick.lineJoinStyle) = (2.8, .round, .round)
            UIColor.onLake.side(dark: dark).setStroke()
            tick.stroke()
        }
    }
}
