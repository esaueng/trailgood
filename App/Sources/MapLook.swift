import MapLibre
import TrailKit
import UIKit

/// The lines and signs of DESIGN.md's map table, for the large maps and the small ones.
enum MapLook {
    struct Line {
        var color: UIColor
        var width: Double
        var edge: Double
        /// Dash and gap, points. Empty for an unbroken line.
        var dash: [Double] = []
        var edgeColor = MapLook.edge

        static let walk = Line(color: .go, width: 5.5, edge: 9)
        static let walked = Line(color: .you, width: 4, edge: 7)
        /// The way back, which stands out by its edge in light mode.
        static let back = Line(
            color: .pair(0xFFC12E, 0xFFC12E), width: 7.5, edge: 12, edgeColor: .pair(0x0F2226, 0x0C1210))
        static let closed = Line(color: .stop, width: 5.5, edge: 9, dash: [9, 8])
        /// A part of a route that is on no trail we know.
        static let unknown = Line(color: .pair(0x3C5155, 0xBACACC), width: 3, edge: 6, dash: [3, 7])
        static let other = Line(color: .pair(0x24563B, 0x6FAE8A), width: 2.4, edge: 5, dash: [7, 5])
    }

    static let edge = UIColor.pair(0xFFFFFF, 0x0C1210)
    static let land = UIColor.pair(0xEEF0E2, 0x19211C)
    /// The same by day and night, like the signs along the road.
    static let blue = UIColor(hex: 0x0A47A9)

    // MARK: For MapLibre

    /// The line on its edge, which also shows between the dashes.
    static func layers(_ id: String, _ source: MLNSource, _ line: Line, dark: Bool) -> [MLNLineStyleLayer] {
        func layer(_ part: String, _ color: UIColor, _ width: Double) -> MLNLineStyleLayer {
            let layer = MLNLineStyleLayer(identifier: "\(id)-\(part)", source: source)
            layer.lineColor = NSExpression(forConstantValue: color.side(dark: dark))
            layer.lineWidth = NSExpression(forConstantValue: width)
            layer.lineCap = NSExpression(forConstantValue: "round")
            layer.lineJoin = NSExpression(forConstantValue: "round")
            return layer
        }
        let top = layer("line", line.color, line.width)
        if !line.dash.isEmpty {
            // In widths of the line. The round ends make each dash a width longer.
            top.lineDashPattern = NSExpression(
                forConstantValue: [
                    (line.dash[0] - line.width / 2) / line.width, (line.dash[1] + line.width / 2) / line.width,
                ])
        }
        return [layer("edge", line.edgeColor, line.edge), top]
    }

    static func shape(_ lines: [[Coordinate]]) -> MLNShape {
        MLNMultiPolylineFeature(
            polylines: lines.filter { $0.count >= 2 }.map { line in
                let points = line.map(\.location)
                return MLNPolyline(coordinates: points, count: UInt(points.count))
            })
    }

    static func points(_ places: [Coordinate]) -> MLNShape {
        MLNShapeCollectionFeature(
            shapes: places.map { place in
                let point = MLNPointFeature()
                point.coordinate = place.location
                return point
            })
    }

    static func symbols(_ id: String, _ source: MLNSource, image: String) -> MLNSymbolStyleLayer {
        let layer = MLNSymbolStyleLayer(identifier: id, source: source)
        layer.iconImageName = NSExpression(forConstantValue: image)
        layer.iconPadding = NSExpression(forConstantValue: 2)
        return layer
    }

    /// Words next to a place, where there is room.
    static func words(_ id: String, _ source: MLNSource, _ text: String, dark: Bool) -> MLNSymbolStyleLayer {
        let layer = MLNSymbolStyleLayer(identifier: id, source: source)
        layer.text = NSExpression(forConstantValue: text)
        layer.textFontNames = NSExpression(forConstantValue: ["Noto Sans Medium"])
        layer.textFontSize = NSExpression(forConstantValue: 14)
        layer.textVariableAnchor = NSExpression(forConstantValue: ["left", "right", "top", "bottom"])
        layer.textRadialOffset = NSExpression(forConstantValue: 0.8)
        layer.textColor = NSExpression(forConstantValue: UIColor.ink.side(dark: dark))
        layer.textHaloColor = NSExpression(forConstantValue: land.side(dark: dark))
        layer.textHaloWidth = NSExpression(forConstantValue: 2)
        return layer
    }

    /// Where a route starts, and how far it has got.
    static func mark(_ id: String, _ source: MLNSource, radius: Double, dark: Bool) -> MLNCircleStyleLayer {
        let layer = MLNCircleStyleLayer(identifier: "\(id)-mark", source: source)
        layer.circleColor = NSExpression(forConstantValue: edge.side(dark: dark))
        layer.circleRadius = NSExpression(forConstantValue: radius)
        layer.circleStrokeColor = NSExpression(forConstantValue: UIColor.go.side(dark: dark))
        layer.circleStrokeWidth = NSExpression(forConstantValue: 4)
        return layer
    }

    /// Each hike with its name, where it starts, or where an outline is marked.
    static func names(_ hikes: [Hike]) -> MLNShape {
        MLNShapeCollectionFeature(
            shapes: hikes.compactMap { hike in
                guard let start = hike.mark ?? hike.start else { return nil }
                let point = MLNPointFeature()
                point.coordinate = start.location
                point.attributes = ["name": hike.name]
                return point
            })
    }

    /// You, while nothing says which way you face.
    static func dot(_ source: MLNSource) -> MLNCircleStyleLayer {
        let layer = MLNCircleStyleLayer(identifier: "me", source: source)
        layer.circleColor = NSExpression(forConstantValue: blue)
        layer.circleRadius = NSExpression(forConstantValue: 9)
        layer.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
        layer.circleStrokeWidth = NSExpression(forConstantValue: 3.5)
        return layer
    }

    // MARK: Pictures

    static func closedSign(dark: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 34, height: 34)).image { _ in
            drawClosedSign(at: CGPoint(x: 17, y: 17), size: 30, dark: dark)
        }
    }

    /// The eight-sided `closed` sign, `size` across.
    static func drawClosedSign(at middle: CGPoint, size: Double, dark: Bool) {
        let path = UIBezierPath()
        for corner in 0..<8 {
            let turn = (Double(corner) + 0.5) * .pi / 4
            let point = CGPoint(x: middle.x + size / 2 * cos(turn), y: middle.y + size / 2 * sin(turn))
            if corner == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = min(size / 12, 3.25) * 2
        edge.side(dark: dark).setStroke()
        path.stroke()
        UIColor.stop.side(dark: dark).setFill()
        path.fill()
        edge.side(dark: dark).setFill()
        UIRectFill(
            CGRect(x: middle.x - size * 0.267, y: middle.y - size * 0.075, width: size * 0.533, height: size * 0.15))
    }

    static let parkingSign: UIImage = {
        let box = CGRect(x: 0, y: 0, width: 30, height: 30)
        return UIGraphicsImageRenderer(size: box.size).image { _ in
            UIColor.white.setFill()
            UIBezierPath(roundedRect: box.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 8).fill()
            blue.setFill()
            UIBezierPath(roundedRect: box.insetBy(dx: 3.25, dy: 3.25), cornerRadius: 6).fill()
            draw("P", font: UIFont(name: "NationalPark-Bold", size: 17), color: .white, in: box)
        }
    }()

    /// A hike on the map of an area: how long it takes, or that it is closed.
    static func pin(_ text: String, closed: Bool, dark: Bool, traits: UITraitCollection) -> UIImage {
        let font = UIFont(name: "NationalPark-Bold", size: 15).map {
            // The largest sizes would leave no map.
            UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: $0, maximumPointSize: 26, compatibleWith: traits)
        }
        let words = (text as NSString).size(withAttributes: font.map { [.font: $0] })
        let box = CGRect(x: 0, y: 0, width: ceil(words.width) + 26, height: ceil(words.height) + 16)
        return UIGraphicsImageRenderer(size: box.size).image { _ in
            edge.side(dark: dark).setFill()
            UIBezierPath(roundedRect: box, cornerRadius: box.height / 2).fill()
            (closed ? UIColor.stop : .lake).side(dark: dark).setFill()
            let inner = box.insetBy(dx: 2, dy: 2)
            UIBezierPath(roundedRect: inner, cornerRadius: inner.height / 2).fill()
            draw(text, font: font, color: (closed ? edge : .onLake).side(dark: dark), in: box)
        }
    }

    private static func draw(_ text: String, font: UIFont?, color: UIColor, in box: CGRect) {
        let words = NSAttributedString(
            string: text, attributes: [.font: font ?? .boldSystemFont(ofSize: 17), .foregroundColor: color])
        let size = words.size()
        words.draw(at: CGPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2))
    }
}

extension Coordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension MLNCoordinateBounds {
    init?(around places: some Sequence<Coordinate>) {
        var iterator = places.makeIterator()
        guard let first = iterator.next() else { return nil }
        self.init(sw: first.location, ne: first.location)
        while let next = iterator.next() {
            sw.latitude = min(sw.latitude, next.latitude)
            sw.longitude = min(sw.longitude, next.longitude)
            ne.latitude = max(ne.latitude, next.latitude)
            ne.longitude = max(ne.longitude, next.longitude)
        }
    }
}

extension Hike {
    /// The lines of a map, by how they look.
    struct Drawn {
        var walk: [[Coordinate]] = []
        var other: [[Coordinate]] = []
        var closed: [[Coordinate]] = []
        /// On no trail we know.
        var unknown: [[Coordinate]] = []
    }

    /// Where something is closed that can't be shown, no line looks like one to follow.
    var drawn: Drawn {
        if let route { return Drawn(walk: [route.line], other: lines, closed: lines(.closed)) }
        if access.status == .closed { return Drawn(closed: lines) }
        return hasUnplacedClosure
            ? Drawn(other: lines, closed: lines(.closed)) : Drawn(walk: lines, closed: lines(.closed))
    }
}

extension RoutePlan {
    /// Also when it can't be walked, to show where that is. Then nothing looks like a way to follow where a closure can't
    /// be shown.
    var drawn: Hike.Drawn {
        if isReady { return hike.drawn }
        return Hike.Drawn(
            walk: unplaced.isEmpty ? known : [], other: hike.lines + (unplaced.isEmpty ? [] : known),
            closed: hike.lines(.closed) + (unplaced.isEmpty ? closed : []),
            unknown: unknown + (unplaced.isEmpty ? [] : closed))
    }
}
