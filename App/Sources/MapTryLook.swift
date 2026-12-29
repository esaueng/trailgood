import MapLibre
import TrailKit
import UIKit

/// What stands for the trails from far out, in the three looks that are tried out.
@MainActor
final class MapTryLook {
    private let look: MapTry
    private let isDark: Bool
    private let regions: MLNShapeSource
    private var places: [MLNShapeSource] = []
    private let points: MLNShapeSource

    /// From here on each trail is its own line.
    private static let near = 9.5
    private static let parks = 6.4
    private static let steps = [6.4, 7.2, 8, 8.8]

    init(_ look: MapTry, _ trails: MLNShapeSource, closed: [String], in style: MapLayers) {
        (self.look, isDark) = (look, style.isDark)
        regions = style.source("try-regions")
        points = style.source("try-points")
        let dark = style.isDark
        for size in 0..<3 {
            for isClosed in [false, true] {
                style.style.setImage(Self.disc(size, hasClosed: isClosed, dark: dark), forName: "disc-\(size)-\(isClosed)")
            }
        }
        style.style.setImage(Self.sign(18, dark: dark), forName: "closed-small")
        switch look {
        case .marks:
            let far = marks("try-regions", regions, dark: dark)
            far.maximumZoomLevel = Float(Self.parks)
            style.add(far)
            for (step, next) in zip(Self.steps, Self.steps.dropFirst() + [Self.near]) {
                let source = style.source("try-places-\(step)")
                places.append(source)
                let near = marks("try-places-\(step)", source, dark: dark)
                (near.minimumZoomLevel, near.maximumZoomLevel) = (Float(step), Float(next))
                style.add(near)
            }
            for case let towns as MLNSymbolStyleLayer in style.style.layers where towns.identifier.hasPrefix("name-town") {
                // Next to a mark, and not hidden by it.
                towns.textVariableAnchor = NSExpression(
                    forMLNStepping: .zoomLevelVariable,
                    from: NSExpression(forConstantValue: ["center", "top", "bottom", "left", "right"]),
                    // From here on there are no marks, and a region has the same names once more.
                    stops: NSExpression(
                        forConstantValue: [9 as NSNumber: NSExpression(forConstantValue: ["center"])]))
                towns.textRadialOffset = NSExpression(forConstantValue: 1.2)
                towns.textJustification = NSExpression(forConstantValue: "auto")
            }
        case .lines:
            let line = far("try-far", trails, MapLook.Line.other.color.side(dark: dark))
            line.lineWidth = Self.growing([4: 0.7, 7: 1.1, 9: 1.5])
            line.lineOpacity = Self.growing([4: 0.85, 7: 1])
            line.predicate = NSPredicate(format: "NOT (id IN %@)", closed)
            let shut = far("try-far-closed", trails, UIColor.stop.side(dark: dark))
            shut.lineWidth = Self.growing([4: 1, 7: 1.5, 9: 2])
            shut.predicate = NSPredicate(format: "id IN %@", closed)
            for line in [line, shut] { style.addUnderNames(line) }
            signs(in: style)
        case .tint:
            // Each trail glows, so where there are many it is brighter, and it is never a shape of its own.
            for (part, wide, strong) in [("wide", 1.0, 0.10), ("narrow", 0.4, 0.22)] {
                let glow = far("try-glow-\(part)", trails, UIColor.lake.side(dark: dark))
                glow.lineWidth = Self.growing([4: 9 * wide, 7: 12 * wide, 9: 16 * wide])
                glow.lineBlur = Self.growing([4: 8 * wide, 7: 11 * wide, 9: 14 * wide])
                glow.lineOpacity = Self.growing([4: strong, 6: strong * 0.9, 8: strong * 0.35, 9: 0])
                glow.predicate = NSPredicate(format: "NOT (id IN %@)", closed)
                style.addUnderNames(glow)
            }
            for (id, isClosed) in [("try-far", false), ("try-far-closed", true)] {
                let color = isClosed ? UIColor.stop.side(dark: dark) : MapLook.Line.other.color.side(dark: dark)
                let line = far(id, trails, color)
                line.lineWidth = Self.growing([7: 0.9, 9: 1.5])
                line.lineOpacity = Self.growing([7: 0, 8: 1])
                line.predicate = NSPredicate(format: isClosed ? "id IN %@" : "NOT (id IN %@)", closed)
                line.minimumZoomLevel = 7
                style.addUnderNames(line)
            }
            signs(in: style)
        }
    }

    private func far(_ id: String, _ trails: MLNShapeSource, _ color: UIColor) -> MLNLineStyleLayer {
        let line = MLNLineStyleLayer(identifier: id, source: trails)
        line.lineColor = NSExpression(forConstantValue: color)
        line.lineCap = NSExpression(forConstantValue: "round")
        line.lineJoin = NSExpression(forConstantValue: "round")
        line.maximumZoomLevel = 9
        return line
    }

    /// Closed trails from far out: a small sign, where there is room for it.
    private func signs(in style: MapLayers) {
        let signs = MapLook.symbols("try-closed", points, image: "closed-small")
        signs.predicate = NSPredicate(format: "closed == YES")
        signs.maximumZoomLevel = Float(Self.near)
        style.add(signs)
    }

    private static func growing(_ stops: [Int: Double], _ base: Double = 1) -> NSExpression {
        NSExpression(
            forMLNInterpolating: .zoomLevelVariable, curveType: base == 1 ? .linear : .exponential,
            parameters: base == 1 ? nil : NSExpression(forConstantValue: base),
            stops: NSExpression(forConstantValue: stops as [NSNumber: Double]))
    }

    private func marks(_ id: String, _ source: MLNShapeSource, dark: Bool) -> MLNSymbolStyleLayer {
        let layer = MLNSymbolStyleLayer(identifier: id, source: source)
        layer.iconImageName = NSExpression(forKeyPath: "disc")
        layer.text = NSExpression(forKeyPath: "count")
        layer.textFontNames = NSExpression(forConstantValue: ["Noto Sans Medium"])
        layer.textFontSize = NSExpression(forConstantValue: 12)
        layer.textColor = NSExpression(forConstantValue: UIColor.lake.side(dark: dark))
        layer.iconAllowsOverlap = NSExpression(forConstantValue: true)
        layer.textAllowsOverlap = NSExpression(forConstantValue: true)
        layer.iconPadding = NSExpression(forConstantValue: 1)
        layer.textPadding = NSExpression(forConstantValue: 0)
        // The largest first.
        layer.symbolSortKey = NSExpression(forKeyPath: "order")
        return layer
    }

    /// The other lines are thinner from far out, and there all the way.
    static func change(_ line: MLNLineStyleLayer, width: Double) {
        let isEdge = line.identifier == "trails-edge"
        switch MapTry.now {
        case .lines, .tint:
            line.minimumZoomLevel = 9
            line.lineWidth = growing(isEdge ? [9: width * 0.3, 13: width] : [9: width * 0.6, 11: width * 0.8, 13: width])
        default: break
        }
    }

    func draw(_ hikes: [Hike]) {
        let marked = hikes.compactMap { hike in hike.mark.map { (hike: hike, at: $0) } }
        points.shape = MLNShapeCollectionFeature(
            shapes: marked.map { hike, at in
                let point = MLNPointFeature()
                point.coordinate = at.location
                point.attributes = ["closed": hike.access.status == .closed, "id": hike.id]
                return point
            })
        guard look == .marks else { return }
        func shapes(_ groups: [[(hike: Hike, at: Coordinate)]], at places: [Coordinate]) -> MLNShape {
            MLNShapeCollectionFeature(
                shapes: zip(groups, places).map { group, place in
                    let point = MLNPointFeature()
                    point.coordinate = place.location
                    let hasClosed = group.contains { $0.hike.access.status == .closed }
                    let size = group.count < 10 ? 0 : group.count < 100 ? 1 : 2
                    point.attributes = [
                        "count": "\(group.count)", "disc": "disc-\(size)-\(hasClosed)", "order": -group.count,
                    ]
                    return point
                })
        }
        let all = Array(Dictionary(grouping: marked) { $0.hike.region ?? "" }.values)
        regions.shape = shapes(all, at: all.map(middle))
        let parks = Dictionary(grouping: marked) { "\($0.hike.region ?? "") \($0.hike.place)" }.values
            .sorted { ($0.count, $1[0].hike.id) > ($1.count, $0[0].hike.id) }
        for (step, source) in zip(Self.steps, places) {
            // Those that would touch are one: the smaller joins the larger next to it.
            let reach = 46 * 78_271.5 * cos(44.5 * .pi / 180) / exp2(step)
            var joined: [(at: Coordinate, hikes: [(hike: Hike, at: Coordinate)])] = []
            for park in parks {
                let at = middle(of: park)
                let near = joined.indices.min { at.distance(to: joined[$0].at) < at.distance(to: joined[$1].at) }
                if let near, at.distance(to: joined[near].at) < reach { joined[near].hikes += park } else {
                    joined.append((at, park))
                }
            }
            source.shape = shapes(joined.map(\.hikes), at: joined.map(\.at))
        }
    }

    /// On the trail nearest to the middle, so never in a lake.
    private func middle(of group: [(hike: Hike, at: Coordinate)]) -> Coordinate {
        let middle = Coordinate(
            latitude: group.map(\.at.latitude).reduce(0, +) / Double(group.count),
            longitude: group.map(\.at.longitude).reduce(0, +) / Double(group.count))
        return group.min { middle.distance(to: $0.at) < middle.distance(to: $1.at) }!.at
    }

    private static func sign(_ size: Double, dark: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: size + 4, height: size + 4)).image { _ in
            MapLook.drawClosedSign(at: CGPoint(x: size / 2 + 2, y: size / 2 + 2), size: size, dark: dark)
        }
    }

    private static func disc(_ size: Int, hasClosed: Bool, dark: Bool) -> UIImage {
        let across = [24.0, 29, 34][size]
        // With room on all sides for the sign, so that the number is in the middle.
        let box = CGRect(x: 0, y: 0, width: across + 14, height: across + 14)
        return UIGraphicsImageRenderer(size: box.size).image { _ in
            let ring = UIBezierPath(ovalIn: box.insetBy(dx: 8, dy: 8))
            UIColor.paper.side(dark: dark).setFill()
            ring.fill()
            UIColor.lake.side(dark: dark).setStroke()
            ring.lineWidth = 1.6
            ring.stroke()
            if hasClosed {
                MapLook.drawClosedSign(at: CGPoint(x: box.maxX - 10, y: 10), size: 15, dark: dark)
            }
        }
    }
}
