import MapLibre
import TrailKit
import UIKit

extension MapScene {
    /// What of a hike goes to TrailGood, and what stays on the iPhone.
    struct Parting: Equatable {
        var goes: [[Coordinate]] = []
        var staysHere: [[Coordinate]] = []
        /// Everything in them is left out.
        var circles: [HikeCut.Circle] = []
    }
}

extension MapLine {
    /// What isn't sent. Where the hiker walked is blue, and this is as quiet as what the map isn't sure of.
    static let staysHere = MapLine(color: .soft, width: 3.4, edge: 5, dots: 7)
}

/// What goes is the line of where the hiker walked, and what stays is a row of gray dots.
final class SendPart: MapPart {
    private var sources: (circles: MLNShapeSource, staysHere: MLNShapeSource, goes: MLNShapeSource)?
    private var drawn: MapScene.Parting?

    func add(to style: MapLayers) {
        let sources = (
            circles: style.source("left-out"), staysHere: style.source("stays-here"), goes: style.source("goes")
        )
        let ground = MLNFillStyleLayer(identifier: "left-out", source: sources.circles)
        ground.fillColor = NSExpression(forConstantValue: UIColor.soft.side(dark: style.isDark))
        ground.fillOpacity = NSExpression(forConstantValue: 0.16)
        style.addUnderNames(ground)
        let looks: [(String, MLNShapeSource, MapLook.Line)] = [
            ("stays-here", sources.staysHere, .staysHere), ("goes", sources.goes, .walked),
        ]
        for (id, source, look) in looks {
            for layer in MapLook.layers(id, source, look, dark: style.isDark) { style.addUnderNames(layer) }
        }
        self.sources = sources
        show()
    }

    func draw(_ scene: MapScene) {
        guard drawn != scene.parting else { return }
        drawn = scene.parting
        show()
    }

    private func show() {
        guard let sources else { return }
        let drawn = drawn ?? MapScene.Parting()
        sources.goes.shape = MapLook.shape(drawn.goes)
        sources.staysHere.shape = MapLook.shape(drawn.staysHere)
        sources.circles.shape = MLNShapeCollectionFeature(
            shapes: drawn.circles.map { circle in
                let edge = circle.edge.map(\.location)
                return MLNPolygonFeature(coordinates: edge, count: UInt(edge.count))
            })
    }
}

extension HikeCut.Circle {
    /// As a line around it.
    var edge: [Coordinate] {
        let north = radius / 111_195
        let east = north / cos(middle.latitude * .pi / 180)
        return (0...72).map { step in
            let turn = Double(step) * .pi / 36
            return Coordinate(
                latitude: middle.latitude + north * cos(turn), longitude: middle.longitude + east * sin(turn))
        }
    }
}
