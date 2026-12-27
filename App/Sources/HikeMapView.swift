import MapLibre
import SwiftUI
import TrailKit

enum MapColor {
    static let trail = UIColor(red: 0.85, green: 0.28, blue: 0.06, alpha: 1)
    static let closed = UIColor(white: 0.25, alpha: 1)
    static let reroute = UIColor(red: 0.5, green: 0.2, blue: 0.7, alpha: 1)
}

/// The offline map with one hike's trail and parking, and the walk so far while following.
struct HikeMapView: UIViewRepresentable {
    enum Tracking {
        case none, follow, heading
    }

    let hike: Hike
    let pack: OfflinePack
    var path: [[Coordinate]] = []
    var showsUser = false
    var tracking: Binding<Tracking> = .constant(.none)
    /// Space covered by panels, kept clear when the map is fitted or centered.
    var insets = UIEdgeInsets(top: 32, left: 32, bottom: 32, right: 32)

    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        // Given a style from the start: without one MapLibre asks the web for its demo style.
        let map = MLNMapView(frame: .zero, styleURL: context.coordinator.styleURL(dark: colorScheme == .dark))
        map.delegate = context.coordinator
        // The app says which map this is in Sources; the (i) button lists the map's own credits.
        map.logoView.isHidden = true
        map.attributionButtonPosition = .bottomLeft
        map.compassViewPosition = .topRight
        map.minimumZoomLevel = 6
        map.maximumZoomLevel = 18
        map.automaticallyAdjustsContentInset = false
        map.accessibilityIdentifier = "map"
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.useStyle(on: map, dark: colorScheme == .dark)
        if map.contentInset != insets { map.setContentInset(insets, animated: false, completionHandler: nil) }
        coordinator.fitOnce(map)
        coordinator.drawPath(on: map)
        if map.showsUserLocation != showsUser { map.showsUserLocation = showsUser }
        coordinator.track(on: map)
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: HikeMapView
        private var isDark: Bool?
        private var hasFitted = false
        private var walked: MLNShapeSource?
        private var drawnPoints = -1

        init(_ parent: HikeMapView) { self.parent = parent }

        func useStyle(on map: MLNMapView, dark: Bool) {
            guard isDark != dark else { return }
            walked = nil
            map.styleURL = styleURL(dark: dark)
        }

        func styleURL(dark: Bool) -> URL? {
            isDark = dark
            do {
                return try MapStyle.url(pack: parent.pack.folder, dark: dark)
            } catch {
                assertionFailure("No map style: \(error)")
                return nil
            }
        }

        /// Shows the whole trail, once the map has a size.
        func fitOnce(_ map: MLNMapView) {
            guard !hasFitted, map.bounds.width > 0, let bounds = parent.hike.bounds else { return }
            hasFitted = true
            map.setVisibleCoordinateBounds(bounds, edgePadding: .zero, animated: false, completionHandler: nil)
        }

        /// Follows the hiker. Only after the map is fitted: that moves the map, which stops tracking.
        func track(on map: MLNMapView) {
            let mode: MLNUserTrackingMode =
                switch parent.tracking.wrappedValue {
                case .none: .none
                case .follow: .follow
                case .heading: .followWithHeading
                }
            guard hasFitted, parent.showsUser, map.userTrackingMode != mode else { return }
            if mode != .none, map.zoomLevel < 14 { map.setZoomLevel(15, animated: false) }
            map.setUserTrackingMode(mode, animated: true, completionHandler: nil)
        }

        func mapViewDidFinishLoadingMap(_ mapView: MLNMapView) {
            fitOnce(mapView)
            track(on: mapView)
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            let hike = parent.hike
            let trail = MLNShapeSource(identifier: "trail", shape: Self.shape(hike.lines), options: nil)
            let walked = MLNShapeSource(identifier: "walked", shape: nil, options: nil)
            let parking = MLNShapeSource(
                identifier: "parking",
                shape: MLNShapeCollectionFeature(
                    shapes: hike.parking.map { place in
                        let point = MLNPointFeature()
                        point.coordinate = place.coordinate.location
                        return point
                    }), options: nil)
            let isClosed = hike.access.status == .closed
            // On a trail that is all closed, the trail itself is drawn that way.
            let shut = isClosed ? [] : hike.lines(.closed)
            let closed = MLNShapeSource(identifier: "closed", shape: Self.shape(shut), options: nil)
            let reroute = MLNShapeSource(
                identifier: "reroute", shape: Self.shape(isClosed ? [] : hike.lines(.reroute)), options: nil)
            let barriers = MLNShapeSource(
                identifier: "barriers",
                shape: MLNShapeCollectionFeature(
                    shapes: shut.map { line in
                        let point = MLNPointFeature()
                        point.coordinate = line[line.count / 2].location
                        return point
                    }), options: nil)
            for source in [trail, reroute, closed, walked, parking, barriers] { style.addSource(source) }

            // Under the names, so they stay readable.
            let labels = style.layers.first { $0 is MLNSymbolStyleLayer }
            func add(_ layer: MLNStyleLayer) {
                if let labels { style.insertLayer(layer, below: labels) } else { style.addLayer(layer) }
            }
            add(Self.line("trail-edge", trail, color: .white, width: 7))
            let line = Self.line("trail-line", trail, color: isClosed ? MapColor.closed : MapColor.trail, width: 4)
            if isClosed { line.lineDashPattern = Self.closedDash }
            add(line)
            add(Self.line("reroute-line", reroute, color: MapColor.reroute, width: 4))
            // White first, so the trail's own color does not show between the dashes.
            add(Self.line("closed-edge", closed, color: .white, width: 7))
            let closedLine = Self.line("closed-line", closed, color: MapColor.closed, width: 4)
            closedLine.lineDashPattern = Self.closedDash
            add(closedLine)
            add(Self.line("walked-line", walked, color: .systemBlue, width: 5))

            if let image = Self.parkingImage { style.setImage(image, forName: "trail-parking") }
            let signs = MLNSymbolStyleLayer(identifier: "parking-signs", source: parking)
            signs.iconImageName = NSExpression(forConstantValue: "trail-parking")
            signs.iconAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(signs)

            // A short closed stretch is too small to see on a long trail, so each has a sign.
            if let image = Self.closedImage { style.setImage(image, forName: "trail-closed") }
            let closedSigns = MLNSymbolStyleLayer(identifier: "closed-signs", source: barriers)
            closedSigns.iconImageName = NSExpression(forConstantValue: "trail-closed")
            closedSigns.iconAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(closedSigns)

            self.walked = walked
            drawnPoints = -1
            drawPath(on: mapView)
        }

        func drawPath(on map: MLNMapView) {
            let points = parent.path.reduce(0) { $0 + $1.count }
            guard let walked, points != drawnPoints else { return }
            drawnPoints = points
            walked.shape = Self.shape(parent.path)
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            // Only a hiker moving the map stops tracking. Told later, as this can arrive during a view update.
            guard reason.contains(.gesturePan), parent.tracking.wrappedValue != .none else { return }
            let tracking = parent.tracking
            Task { tracking.wrappedValue = .none }
        }

        private static let closedDash = NSExpression(forConstantValue: [1.5, 1.5])

        private static let closedImage: UIImage? = {
            let size = CGSize(width: 24, height: 24)
            return UIGraphicsImageRenderer(size: size).image { _ in
                UIColor.white.setFill()
                UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()
                UIColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)).fill()
                UIColor.white.setFill()
                UIBezierPath(rect: CGRect(x: 6, y: 10, width: 12, height: 4)).fill()
            }
        }()

        private static let parkingImage: UIImage? = {
            let size = CGSize(width: 24, height: 24)
            return UIGraphicsImageRenderer(size: size).image { context in
                UIColor.white.setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6).fill()
                UIColor(red: 0.1, green: 0.4, blue: 0.75, alpha: 1).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2), cornerRadius: 4)
                    .fill()
                let text = NSAttributedString(
                    string: "P",
                    attributes: [.font: UIFont.boldSystemFont(ofSize: 15), .foregroundColor: UIColor.white])
                let bounds = text.size()
                text.draw(at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2))
            }
        }()

        private static func line(_ id: String, _ source: MLNSource, color: UIColor, width: Double) -> MLNLineStyleLayer
        {
            let layer = MLNLineStyleLayer(identifier: id, source: source)
            layer.lineColor = NSExpression(forConstantValue: color)
            layer.lineWidth = NSExpression(forConstantValue: width)
            layer.lineCap = NSExpression(forConstantValue: "round")
            layer.lineJoin = NSExpression(forConstantValue: "round")
            return layer
        }

        private static func shape(_ lines: [[Coordinate]]) -> MLNShape {
            MLNMultiPolylineFeature(
                polylines: lines.filter { $0.count >= 2 }.map { line in
                    let points = line.map(\.location)
                    return MLNPolyline(coordinates: points, count: UInt(points.count))
                })
        }
    }
}

extension Coordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension Hike {
    var bounds: MLNCoordinateBounds? {
        let points = lines.flatMap(\.self)
        guard let south = points.map(\.latitude).min(), let north = points.map(\.latitude).max(),
            let west = points.map(\.longitude).min(), let east = points.map(\.longitude).max()
        else { return nil }
        return MLNCoordinateBounds(
            sw: CLLocationCoordinate2D(latitude: south, longitude: west),
            ne: CLLocationCoordinate2D(latitude: north, longitude: east))
    }
}
