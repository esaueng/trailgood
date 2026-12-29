import MapLibre
import TrailKit
import UIKit

/// The lines and signs of DESIGN.md's map table, for the large maps and the small ones.
enum MapLook {
    typealias Line = MapLine

    static let edge = Shade.mapEdge
    static let land = UIColor.of(.land)
    /// The same by day and night, like the signs along the road.
    static let blue = UIColor(hex: 0x0A47A9)

    // MARK: For MapLibre

    /// The line on its edge, which also shows between the dashes.
    static func layers(_ id: String, _ source: MLNSource, _ line: Line, dark: Bool) -> [MLNLineStyleLayer] {
        func layer(_ part: String, _ color: Shade, _ width: Double) -> MLNLineStyleLayer {
            let layer = MLNLineStyleLayer(identifier: "\(id)-\(part)", source: source)
            layer.lineColor = NSExpression(forConstantValue: color.side(dark: dark))
            layer.lineWidth = NSExpression(forConstantValue: width)
            layer.lineCap = NSExpression(forConstantValue: "round")
            layer.lineJoin = NSExpression(forConstantValue: "round")
            return layer
        }
        let top = layer("line", line.color, line.width)
        if let dots = line.dots {
            top.lineDashPattern = NSExpression(forConstantValue: [0, dots / line.width])
        } else if !line.dash.isEmpty {
            // In widths of the line. The round ends make each dash a width longer.
            top.lineDashPattern = NSExpression(
                forConstantValue: line.dash.enumerated().map { index, length in
                    let change = index.isMultiple(of: 2) ? -line.width / 2 : line.width / 2
                    return max(length + change, 0) / line.width
                })
        }
        return line.edge > 0 ? [layer("edge", line.edgeColor, line.edge), top] : [top]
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

    /// The top of a hill, in the color of the names, on an edge of land.
    static func peakSign(dark: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 14)).image { _ in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 8, y: 2.5))
            path.addLine(to: CGPoint(x: 13.5, y: 11.5))
            path.addLine(to: CGPoint(x: 2.5, y: 11.5))
            path.close()
            path.lineJoinStyle = .round
            path.lineWidth = 3.5
            land.side(dark: dark).setStroke()
            path.stroke()
            UIColor.ink.side(dark: dark).setFill()
            path.fill()
        }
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

extension RoutePlan {
    /// Also when it can't be walked, to show where that is. Then nothing looks like a way to follow where a closure can't
    /// be shown.
    var drawn: Hike.Drawn {
        if isReady { return hike.drawn }
        return Hike.Drawn(
            hike, walk: unplaced.isEmpty ? known : [], other: hike.lines + (unplaced.isEmpty ? [] : known),
            closed: hike.lines(.closed) + (unplaced.isEmpty ? closed : []),
            unknown: unknown + own + (unplaced.isEmpty ? [] : closed))
    }
}
