import MapLibre
import SwiftUI
import TrailKit

/// All trails, the closed ones marked, and the route so far. A tap tells the place and how far, m, a finger is out.
struct BuildMap: UIViewRepresentable {
    let builder: RouteBuilder
    let pack: [Hike]
    let folder: OfflinePack?
    /// What to show first.
    let hike: Hike?
    let plan: RoutePlan?
    let place: Coordinate?
    /// Too much is on the map to tell one trail from another, so a tap looks closer.
    @Binding var isFar: Bool
    let tap: (Coordinate, Double) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// As far out as this, m for each point, a tap doesn't choose yet.
    private static let far = 20.0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SizedMapView {
        let coordinator = context.coordinator
        let map = SizedMapView(frame: .zero, styleURL: coordinator.styleURL(dark: colorScheme == .dark))
        map.delegate = coordinator
        map.setUp()
        map.allowsRotating = false
        map.allowsTilting = false
        map.onResize = { [weak coordinator] in
            coordinator?.fit($0)
            coordinator?.hold($0)
        }
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap))
        for other in map.gestureRecognizers ?? [] where other is UITapGestureRecognizer { tap.require(toFail: other) }
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: SizedMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.useStyle(on: map, dark: colorScheme == .dark)
        coordinator.fit(map)
        coordinator.draw()
    }

    /// The route so far, else the hike, else the hikes near the hiker.
    private var first: MLNCoordinateBounds? {
        if let plan { return MLNCoordinateBounds(around: plan.route.line) }
        if builder.isRoute { return MLNCoordinateBounds(around: builder.line) }
        if let hike { return MLNCoordinateBounds(around: hike.lines.joined()) }
        return .near(place, of: pack)
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: BuildMap
        private var isDark = false
        private var fitted = CGSize.zero
        private var isMoved = false
        private var isGliding = false
        private var height = 0.0
        private var route: MLNShapeSource?
        private var start: MLNShapeSource?
        private var end: MLNShapeSource?
        private var me: MLNShapeSource?
        /// The route and its start, which is there before the route.
        private var drawn: (line: [Coordinate], start: Coordinate?)?
        /// Nil until it is drawn, also when that is nowhere.
        private var drawnPlace: Coordinate??

        init(_ parent: BuildMap) { self.parent = parent }

        func useStyle(on map: MLNMapView, dark: Bool) {
            guard isDark != dark else { return }
            (route, start, end, me) = (nil, nil, nil, nil)
            map.styleURL = styleURL(dark: dark)
        }

        func styleURL(dark: Bool) -> URL? {
            isDark = dark
            return parent.folder.flatMap { MapStyle.url(of: $0, dark: dark) }
        }

        /// Until the hiker moves it or taps: the words below the map change its height all the time.
        func fit(_ map: SizedMapView) {
            let size = map.laidOutSize
            guard size.width > 0, size != fitted, !isMoved, let bounds = parent.first else { return }
            fitted = size
            map.setVisibleCoordinateBounds(
                bounds, edgePadding: UIEdgeInsets(top: 34, left: 34, bottom: 34, right: 34), animated: false,
                completionHandler: nil)
            if map.zoomLevel > 16 { map.setZoomLevel(16, animated: false) }
            look(map)
        }

        /// The words below the map change its height, which would move the trails from under the finger. So what is at the
        /// top stays there, unless that hides the end of the route.
        func hold(_ map: SizedMapView) {
            let (old, new) = (height, map.laidOutSize.height)
            height = new
            guard isMoved, !isGliding, old > 0, new > 0, old != new else { return }
            // MapLibre has kept the middle in the middle.
            let x = map.bounds.midX
            map.setCenter(map.convert(CGPoint(x: x, y: new - old / 2), toCoordinateFrom: map), animated: false)
            guard let end = parent.builder.end else { return }
            let point = map.convert(end.location, toPointTo: map)
            let clear = map.bounds.insetBy(dx: 30, dy: 40)
            guard map.bounds.contains(CGPoint(x: point.x, y: clear.midY)), !clear.contains(point) else { return }
            let hidden = point.y - min(max(point.y, clear.minY), clear.maxY)
            map.setCenter(
                map.convert(CGPoint(x: x, y: map.bounds.midY + hidden), toCoordinateFrom: map),
                animated: !parent.reduceMotion)
        }

        private func scale(of map: MLNMapView) -> Double {
            map.metersPerPoint(atLatitude: map.centerCoordinate.latitude)
        }

        private func look(_ map: MLNMapView) {
            let isFar = scale(of: map) > BuildMap.far
            let binding = parent.$isFar
            // This can come during a view update.
            if binding.wrappedValue != isFar { Task { binding.wrappedValue = isFar } }
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            let gestures: MLNCameraChangeReason = [
                .gesturePan, .gesturePinch, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom,
            ]
            if !reason.isDisjoint(with: gestures) { isMoved = true }
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) { look(mapView) }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            func source(_ id: String, _ shape: MLNShape?) -> MLNShapeSource {
                let source = MLNShapeSource(identifier: id, shape: shape, options: nil)
                style.addSource(source)
                return source
            }
            let network = parent.builder.network
            let route = source("route", nil)
            let start = source("start", nil)
            let end = source("end", nil)
            let me = source("me", nil)
            let names = style.layers.first { $0 is MLNSymbolStyleLayer }
            for layer in [
                MapLook.layers("trails", source("trails", MapLook.shape(network.open)), .other, dark: isDark),
                MapLook.layers("route", route, .walk, dark: isDark),
                MapLook.layers("closed", source("closed", MapLook.shape(network.closed)), .closed, dark: isDark),
            ].joined() {
                if let names { style.insertLayer(layer, below: names) } else { style.addLayer(layer) }
            }
            // The names of the hikes while the map is too far out for those of the trails.
            let hikes = source("hikes", MapLook.names(parent.pack))
            let labels = MapLook.words("hike-names", hikes, "", dark: isDark)
            labels.text = NSExpression(forKeyPath: "name")
            labels.maximumZoomLevel = 12.5
            style.addLayer(labels)

            style.setImage(MapLook.closedSign(dark: isDark), forName: "closed-sign")
            let middles = MapLook.points(network.closed.map { $0[$0.count / 2] })
            style.addLayer(MapLook.symbols("closed-signs", source("middles", middles), image: "closed-sign"))
            style.setImage(MapLook.parkingSign, forName: "parking-sign")
            let parking = MapLook.symbols(
                "parking-signs", source("parking", MapLook.points(parent.pack.flatMap(\.parking).map(\.coordinate))),
                image: "parking-sign")
            parking.minimumZoomLevel = 11
            style.addLayer(parking)
            style.addLayer(MapLook.dot(me))
            for (id, source, radius) in [("end", end, 7.0), ("start", start, 9)] {
                style.addLayer(MapLook.mark(id, source, radius: radius, dark: isDark))
            }
            style.addLayer(MapLook.words("start-word", start, "Start", dark: isDark))

            (self.route, self.start, self.end, self.me) = (route, start, end, me)
            (drawn, drawnPlace) = (nil, nil)
            draw()
        }

        func draw() {
            if let me, drawnPlace != .some(parent.place) {
                drawnPlace = .some(parent.place)
                me.shape = parent.place.map { MapLook.points([$0]) }
            }
            guard let route else { return }
            let line = parent.builder.line
            let start = parent.builder.start
            if let drawn, drawn == (line, start) { return }
            drawn = (line, start)
            route.shape = MapLook.shape([line])
            self.start?.shape = MapLook.points([start].compactMap(\.self))
            end?.shape = MapLook.points([parent.builder.end].compactMap(\.self))
        }

        @objc func tap(_ tap: UITapGestureRecognizer) {
            guard let map = tap.view as? MLNMapView else { return }
            let spot = map.convert(tap.location(in: map), toCoordinateFrom: map)
            let place = Coordinate(latitude: spot.latitude, longitude: spot.longitude)
            isMoved = true
            // Half of what a finger covers.
            let reach = 22 * scale(of: map)
            guard scale(of: map) > BuildMap.far else { return parent.tap(place, reach) }
            let trail = parent.builder.network.nearestTrail(to: place)
            let target = trail.map { $0.distance <= reach ? $0.coordinate : place } ?? place
            isGliding = true
            map.setCenter(
                target.location, zoomLevel: 13.5, direction: 0, animated: !parent.reduceMotion,
                completionHandler: { [weak self] in self?.isGliding = false })
        }
    }
}

extension MLNCoordinateBounds {
    /// The hiker and the nearest hikes, or all of them when none is near.
    static func near(_ place: Coordinate?, of hikes: [Hike]) -> MLNCoordinateBounds? {
        let starts = hikes.compactMap(\.start)
        guard let place else { return MLNCoordinateBounds(around: starts) }
        let nearest = starts.map { ($0, place.distance(to: $0)) }.sorted { $0.1 < $1.1 }.prefix(12)
        // Farther away than 100 km the map doesn't start at the hiker.
        guard let closest = nearest.first, closest.1 < 100_000 else { return MLNCoordinateBounds(around: starts) }
        return MLNCoordinateBounds(around: [place] + nearest.map(\.0))
    }
}
