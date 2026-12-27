import MapLibre
import SwiftUI
import TrailKit

/// All hikes on one map. Each has a pin with its time where there is room, and otherwise a dot.
struct AreaMapView: UIViewRepresentable {
    /// The ones to show, the most important first.
    let hikes: [Hike]
    let pack: OfflinePack
    let place: Coordinate?
    var insets = UIEdgeInsets(top: 32, left: 32, bottom: 32, right: 32)
    let open: (Hike) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var textSize

    /// Farther away than this, m, the map doesn't start at the hiker.
    private static let near = 100_000.0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SizedMapView {
        let coordinator = context.coordinator
        let map = SizedMapView(frame: .zero, styleURL: coordinator.styleURL(dark: colorScheme == .dark))
        map.delegate = coordinator
        map.setUp()
        map.onResize = { [weak coordinator] in coordinator?.fit($0) }
        map.allowsRotating = false
        map.allowsTilting = false
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap))
        for other in map.gestureRecognizers ?? [] where other is UITapGestureRecognizer { tap.require(toFail: other) }
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: SizedMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.useStyle(on: map, dark: colorScheme == .dark)
        if map.contentInset != insets { map.setContentInset(insets, animated: false, completionHandler: nil) }
        coordinator.fit(map)
        coordinator.draw(on: map)
    }

    /// What the map shows first: the hiker and the nearest hikes, or all of them.
    private var first: MLNCoordinateBounds? {
        let starts = pack.hikes.compactMap(\.start)
        guard let place else { return MLNCoordinateBounds(around: starts) }
        let nearest = starts.map { ($0, place.distance(to: $0)) }.sorted { $0.1 < $1.1 }.prefix(12)
        guard let closest = nearest.first, closest.1 < Self.near else { return MLNCoordinateBounds(around: starts) }
        return MLNCoordinateBounds(around: [place] + nearest.map(\.0))
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: AreaMapView
        private var isDark = false
        /// What the map was last fitted to. Nil once the hiker has moved it: then it stays where it is.
        private var fitted: (size: CGSize, hasPlace: Bool)? = (.zero, false)
        private var pins: MLNShapeSource?
        private var me: MLNShapeSource?
        private var drawn: [Hike.ID] = []
        private var drawnSize: DynamicTypeSize?

        init(_ parent: AreaMapView) { self.parent = parent }

        func useStyle(on map: MLNMapView, dark: Bool) {
            guard isDark != dark else { return }
            (pins, me) = (nil, nil)
            map.styleURL = styleURL(dark: dark)
        }

        func styleURL(dark: Bool) -> URL? {
            isDark = dark
            return MapStyle.url(of: parent.pack, dark: dark)
        }

        func fit(_ map: SizedMapView) {
            let now = (size: map.laidOutSize, hasPlace: parent.place != nil)
            guard now.size.width > 0, let fitted, fitted != now, let bounds = parent.first else { return }
            self.fitted = now
            map.setVisibleCoordinateBounds(bounds, edgePadding: .zero, animated: false, completionHandler: nil)
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            let gestures: MLNCameraChangeReason = [
                .gesturePan, .gesturePinch, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom,
            ]
            if !reason.isDisjoint(with: gestures) { fitted = nil }
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            let trails = MLNShapeSource(
                identifier: "trails", shape: MapLook.shape(parent.pack.hikes.flatMap(\.lines)), options: nil)
            let pins = MLNShapeSource(identifier: "pins", shape: nil, options: nil)
            let me = MLNShapeSource(identifier: "me", shape: nil, options: nil)
            for source in [trails, pins, me] { style.addSource(source) }

            let line = MLNLineStyleLayer(identifier: "trails", source: trails)
            line.lineColor = NSExpression(forConstantValue: MapLook.Line.other.color.side(dark: isDark))
            line.lineWidth = NSExpression(forConstantValue: 2)
            if let names = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
                style.insertLayer(line, below: names)
            } else {
                style.addLayer(line)
            }
            for (id, closed, color) in [("dots", false, UIColor.lake), ("dots-closed", true, .stop)] {
                let dots = MLNCircleStyleLayer(identifier: id, source: pins)
                dots.predicate = NSPredicate(format: "closed == %@", NSNumber(value: closed))
                dots.circleColor = NSExpression(forConstantValue: color.side(dark: isDark))
                dots.circleRadius = NSExpression(forConstantValue: 5)
                dots.circleStrokeColor = NSExpression(forConstantValue: MapLook.edge.side(dark: isDark))
                dots.circleStrokeWidth = NSExpression(forConstantValue: 2)
                style.addLayer(dots)
            }
            style.addLayer(MapLook.dot(me))
            let labels = MLNSymbolStyleLayer(identifier: "pins", source: pins)
            labels.iconImageName = NSExpression(forKeyPath: "pin")
            labels.iconPadding = NSExpression(forConstantValue: 3)
            labels.symbolSortKey = NSExpression(forKeyPath: "order")
            style.addLayer(labels)

            (self.pins, self.me) = (pins, me)
            (drawn, drawnSize) = ([], nil)
            draw(on: mapView)
        }

        func draw(on map: MLNMapView) {
            me?.shape = parent.place.map { MapLook.points([$0]) }
            guard let pins, let style = map.style else { return }
            let ids = parent.hikes.map(\.id)
            guard ids != drawn || parent.textSize != drawnSize else { return }
            (drawn, drawnSize) = (ids, parent.textSize)
            let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(parent.textSize))
            pins.shape = MLNShapeCollectionFeature(
                shapes: parent.hikes.enumerated().compactMap { order, hike in
                    guard let start = hike.start else { return nil }
                    let isClosed = hike.access.status == .closed
                    let point = MLNPointFeature()
                    point.coordinate = start.location
                    point.attributes = ["id": hike.id, "closed": isClosed, "order": order]
                    let words = hike.walk.map { Units.duration(hours: $0.hours, brief: true) }
                    if let text = isClosed ? "Closed" : words {
                        // Each text size has its own pictures: MapLibre crashes when one in use changes its size.
                        let name = "pin-\(parent.textSize)-\(text)"
                        point.attributes["pin"] = name
                        if style.image(forName: name) == nil {
                            style.setImage(
                                MapLook.pin(text, closed: isClosed, dark: isDark, traits: traits), forName: name)
                        }
                    }
                    return point
                })
        }

        @objc func tap(_ tap: UITapGestureRecognizer) {
            guard let map = tap.view as? MLNMapView else { return }
            let finger = tap.location(in: map)
            let found = map.visibleFeatures(
                in: CGRect(x: finger.x - 22, y: finger.y - 22, width: 44, height: 44),
                styleLayerIdentifiers: ["pins", "dots", "dots-closed"])
            func distance(_ feature: any MLNFeature) -> Double {
                let point = map.convert(feature.coordinate, toPointTo: map)
                return hypot(point.x - finger.x, point.y - finger.y)
            }
            guard let id = found.min(by: { distance($0) < distance($1) })?.attribute(forKey: "id") as? String,
                let hike = parent.hikes.first(where: { $0.id == id })
            else { return }
            parent.open(hike)
        }
    }
}
