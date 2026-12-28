import MapLibre
import SwiftUI
import TrailKit

/// All hikes of the state on one map. Close up each has a pin with its time where there is room, and otherwise a dot.
struct AreaMapView: UIViewRepresentable {
    /// The ones to show, the most important first.
    let hikes: [Nearby]
    let edition: Edition
    let place: Coordinate?
    var insets = UIEdgeInsets(top: 32, left: 32, bottom: 32, right: 32)
    let open: (Hike) -> Void

    /// Farther out than this a finger covers many trails, and a tap looks closer.
    private static let near = 9.0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SizedMapView {
        let coordinator = context.coordinator
        let map = SizedMapView(frame: .zero, styleURL: coordinator.styleURL(dark: colorScheme == .dark))
        map.delegate = coordinator
        map.setUp()
        // All of Michigan fits on a small phone.
        map.minimumZoomLevel = 4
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
    private var first: MLNCoordinateBounds? { .near(place, of: edition.hikes) }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: AreaMapView
        private var isDark = false
        /// What the map was last fitted to. Nil once the hiker has moved it: then it stays where it is.
        private var fitted: (size: CGSize, hasPlace: Bool)? = (.zero, false)
        private var pins: MLNShapeSource?
        private var me: MLNShapeSource?
        private var trails: MLNShapeSource?
        /// The trails of this edition are on the map, or on their way there.
        private var drawnEdition: Int?
        private var drawn: [AreaPin] = []
        private var drawnSize: DynamicTypeSize?
        /// Nil until it is drawn, also when that is nowhere.
        private var drawnPlace: Coordinate??

        init(_ parent: AreaMapView) { self.parent = parent }

        func useStyle(on map: MLNMapView, dark: Bool) {
            guard isDark != dark else { return }
            (pins, me, trails) = (nil, nil, nil)
            map.styleURL = styleURL(dark: dark)
        }

        func styleURL(dark: Bool) -> URL? {
            isDark = dark
            // Always the map of the state, also where there is a better one: this map shows many regions at once.
            return MapStyle.url(of: Ground(maps: [], hasGaps: true, overview: parent.edition.overview), dark: dark)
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
            let trails = MLNShapeSource(identifier: "trails", shape: nil, options: nil)
            let pins = MLNShapeSource(identifier: "pins", shape: nil, options: nil)
            let me = MLNShapeSource(identifier: "me", shape: nil, options: nil)
            for source in [trails, pins, me] { style.addSource(source) }

            let line = MLNLineStyleLayer(identifier: "trails", source: trails)
            line.lineColor = NSExpression(forConstantValue: MapLook.Line.other.color.side(dark: isDark))
            line.lineWidth = NSExpression(forConstantValue: 2)
            // From farther out there are only dots.
            line.minimumZoomLevel = 8
            if let names = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
                style.insertLayer(line, below: names)
            } else {
                style.addLayer(line)
            }
            for (id, closed, color) in [("dots", false, UIColor.lake), ("dots-closed", true, .stop)] {
                let dots = MLNCircleStyleLayer(identifier: id, source: pins)
                dots.predicate = NSPredicate(format: "closed == %@", NSNumber(value: closed))
                dots.circleColor = NSExpression(forConstantValue: color.side(dark: isDark))
                dots.circleRadius = Self.growing(from: 1.8, to: 5)
                dots.circleStrokeColor = NSExpression(forConstantValue: MapLook.edge.side(dark: isDark))
                dots.circleStrokeWidth = Self.growing(from: 0.5, to: 2)
                style.addLayer(dots)
            }
            style.addLayer(MapLook.dot(me))
            let labels = MLNSymbolStyleLayer(identifier: "pins", source: pins)
            labels.iconImageName = NSExpression(forKeyPath: "pin")
            labels.iconPadding = NSExpression(forConstantValue: 3)
            labels.symbolSortKey = NSExpression(forKeyPath: "order")
            // Times of a few trails out of thousands say nothing.
            labels.minimumZoomLevel = 8
            style.addLayer(labels)

            (self.pins, self.me, self.trails) = (pins, me, trails)
            (drawn, drawnSize, drawnPlace, drawnEdition) = ([], nil, nil, nil)
            draw(on: mapView)
        }

        /// Small while all of the state is on the map.
        private static func growing(from small: Double, to large: Double) -> NSExpression {
            NSExpression(
                forMLNInterpolating: .zoomLevelVariable, curveType: .linear, parameters: nil,
                stops: NSExpression(forConstantValue: [5: small, 9: large]))
        }

        func draw(on map: MLNMapView) {
            if let me, drawnPlace != .some(parent.place) {
                drawnPlace = .some(parent.place)
                me.shape = parent.place.map { MapLook.points([$0]) }
            }
            guard let pins, let trails, let style = map.style else { return }
            if drawnEdition != parent.edition.number {
                drawnEdition = parent.edition.number
                // Read by MapLibre itself, as making 50,000 lines here would stop the app for a moment.
                Task { [edition = parent.edition] in
                    if let file = await TrailLines.file(for: edition), edition.number == drawnEdition {
                        trails.url = file
                    }
                }
            }
            // Not by the edition: the hikes can come from a newer one only later, once the list stands still.
            let areaPins = parent.hikes.compactMap { AreaPin($0.hike) }
            guard areaPins != drawn || parent.textSize != drawnSize else { return }
            (drawn, drawnSize) = (areaPins, parent.textSize)
            let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(parent.textSize))
            pins.shape = MLNShapeCollectionFeature(
                shapes: areaPins.enumerated().map { order, pin in
                    let point = MLNPointFeature()
                    point.coordinate = pin.place.location
                    point.attributes = ["id": pin.id, "closed": pin.isClosed, "order": order]
                    let words = pin.hours.map { Units.duration(hours: $0, brief: true) }
                    if let text = pin.isClosed ? "Closed" : words {
                        // Each text size has its own pictures: MapLibre crashes when one in use changes its size.
                        let name = "pin-\(parent.textSize)-\(text)"
                        point.attributes["pin"] = name
                        if style.image(forName: name) == nil {
                            style.setImage(
                                MapLook.pin(text, closed: pin.isClosed, dark: isDark, traits: traits), forName: name)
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
                let hike = parent.edition.outline(id)
            else { return }
            let others = Set(found.compactMap { $0.attribute(forKey: "id") as? String }).count
            guard map.zoomLevel < AreaMapView.near, others > 1 else { return parent.open(hike) }
            fitted = nil
            map.setCenter(
                map.convert(finger, toCoordinateFrom: map), zoomLevel: min(map.zoomLevel + 2.5, AreaMapView.near + 0.5),
                direction: 0, animated: !parent.reduceMotion, completionHandler: nil)
        }
    }
}

/// All trails of the state as a file that MapLibre reads by itself, off the main thread.
enum TrailLines {
    private static let folder = URL.cachesDirectory.appending(path: "Trails", directoryHint: .isDirectory)

    /// Made once for each edition. Nil when the phone is full: then the map has only the dots.
    @concurrent
    static func file(for edition: Edition) async -> URL? {
        let files = FileManager.default
        let file = folder.appending(path: "trails-\(edition.number)-ids.geojson")
        if files.fileExists(atPath: file.path) { return file }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for old in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                try? files.removeItem(at: old)
            }
            try geoJSON(edition.hikes).write(to: file, options: .atomic)
            return file
        } catch { return nil }
    }

    private static func geoJSON(_ hikes: [Hike]) -> Data {
        var data = Data(#"{"type":"FeatureCollection","features":["#.utf8)
        func add(_ value: Double) {
            let whole = Int((abs(value) * 1e5).rounded())
            if value < 0 { data.append(UInt8(ascii: "-")) }
            data.append(contentsOf: String(whole / 100_000).utf8)
            data.append(UInt8(ascii: "."))
            // The zeros right after the point.
            data.append(contentsOf: String(100_000 + whole % 100_000).utf8.dropFirst())
        }
        for (index, hike) in hikes.enumerated() {
            if index > 0 { data.append(UInt8(ascii: ",")) }
            // Our ids are letters, digits and hyphens. Anything else would have to be escaped.
            let id = hike.id.filter { $0.isLetter || $0.isNumber || "-_.".contains($0) }
            data.append(
                contentsOf:
                    #"{"type":"Feature","properties":{"id":"\#(id)"},"geometry":{"type":"MultiLineString","coordinates":["#
                    .utf8)
            for (index, line) in hike.lines.enumerated() {
                data.append(contentsOf: (index > 0 ? ",[" : "[").utf8)
                for (index, point) in line.enumerated() {
                    data.append(contentsOf: (index > 0 ? ",[" : "[").utf8)
                    add(point.longitude)
                    data.append(UInt8(ascii: ","))
                    add(point.latitude)
                    data.append(UInt8(ascii: "]"))
                }
                data.append(UInt8(ascii: "]"))
            }
            data.append(contentsOf: "]}}".utf8)
        }
        data.append(contentsOf: "]}".utf8)
        return data
    }
}
