import MapLibre
import SwiftUI
import TrailKit

/// The offline map with one hike's trails and parking, and where the hiker walked.
struct HikeMapView: UIViewRepresentable {
    /// What a map shows during a hike: all of the trail, the hiker, or where the hiker has moved it.
    enum Shown { case whole, me, other }

    struct Me: Equatable {
        var place: Coordinate
        /// Degrees true. Nil when the phone doesn't know.
        var facing: Double?
    }

    /// Nil when a newer pack no longer has the hike.
    let hike: Hike?
    let pack: OfflinePack
    /// A route over these trails, also one that can't be walked.
    var plan: RoutePlan?
    var walked: [[Coordinate]] = []
    /// After the hike only where the hiker walked is loud.
    var isOver = false
    /// Where the hiker is before the hike, from one look.
    var place: Coordinate?
    /// Where the hiker is during the hike. Then the names are larger too.
    var me: Me?
    /// The way back, when it is to be seen.
    var back: [Coordinate] = []
    /// What is still to come of the walk during the hike. Nil when there is none to follow.
    var ahead: [[Coordinate]]?
    var isOnTrail = false
    var shown: Binding<Shown> = .constant(.whole)
    /// Space covered by panels, kept clear when the map is fitted or centered.
    var insets = UIEdgeInsets(top: 32, left: 32, bottom: 32, right: 32)

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the whole map shows: the route, or all trails.
    fileprivate var whole: [[Coordinate]] {
        (plan?.route ?? hike?.route).map { [$0.line] } ?? hike?.lines ?? []
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SizedMapView {
        let coordinator = context.coordinator
        // Given a style from the start: without one MapLibre asks the web for its demo style.
        let map = SizedMapView(frame: .zero, styleURL: coordinator.styleURL(dark: colorScheme == .dark))
        map.delegate = coordinator
        map.setUp()
        map.locationManager = coordinator.location
        if isOnTrail {
            map.compassView.isHidden = true
            // Enough to follow someone on foot. More would only cost battery.
            map.preferredFramesPerSecond = MLNMapViewPreferredFramesPerSecond(rawValue: 60)
        }
        map.onResize = { [weak coordinator] in
            coordinator?.fit($0)
            coordinator?.show(on: $0)
            coordinator?.location.tell()
        }
        map.accessibilityIdentifier = "map"
        return map
    }

    func updateUIView(_ map: SizedMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.useStyle(on: map, dark: colorScheme == .dark)
        if map.contentInset != insets { map.setContentInset(insets, animated: false, completionHandler: nil) }
        coordinator.fit(map)
        coordinator.draw()
        coordinator.show(on: map)
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: HikeMapView
        private var isDark = false
        /// The size of the map when it was last fitted.
        private var fitted = CGSize.zero
        private var isMoved = false
        private var hasFitted: Bool { fitted != .zero }
        private var walked: MLNShapeSource?
        private var back: MLNShapeSource?
        private var me: MLNShapeSource?
        private var ahead: MLNShapeSource?
        private var drawnPoints = -1
        private var drawnBack: [Coordinate]?
        private var drawnAhead: [[Coordinate]]?
        /// Nil until it is drawn, also when that is nowhere.
        private var drawnPlace: Coordinate??
        let location = GivenLocation()
        private var showing: Shown?

        init(_ parent: HikeMapView) { self.parent = parent }

        func useStyle(on map: MLNMapView, dark: Bool) {
            guard isDark != dark else { return }
            (walked, back, me, ahead) = (nil, nil, nil, nil)
            map.styleURL = styleURL(dark: dark)
        }

        func styleURL(dark: Bool) -> URL? {
            isDark = dark
            return MapStyle.url(of: parent.pack, dark: dark, detail: parent.isOnTrail ? .trail : .full)
        }

        /// Shows the whole trail, or the whole hike when it is over, until the map is moved.
        func fit(_ map: SizedMapView) {
            let size = map.laidOutSize
            guard size.width > 0, fitted != size, !hasFitted || !isMoved && !parent.isOnTrail else { return }
            let lines = parent.isOver && !parent.walked.isEmpty ? parent.walked : parent.whole
            guard let bounds = MLNCoordinateBounds(around: lines.joined()) else { return }
            fitted = size
            map.setVisibleCoordinateBounds(bounds, edgePadding: .zero, animated: false, completionHandler: nil)
            if map.zoomLevel > 16 { map.setZoomLevel(16, animated: false) }
        }

        /// Follows the hiker, with the way they face up, or shows the whole trail. Only after the map is fitted: that
        /// moves the map, which stops following.
        func show(on map: MLNMapView) {
            guard hasFitted, let me = parent.me else { return }
            location.me = me
            if !map.showsUserLocation { map.showsUserLocation = true }
            let shown = parent.shown.wrappedValue
            guard showing != shown else { return }
            showing = shown
            let glides = !parent.reduceMotion
            switch shown {
            case .other: map.setUserTrackingMode(.none, animated: false, completionHandler: nil)
            case .me:
                if map.zoomLevel < 14 { map.setZoomLevel(15, animated: false) }
                map.setUserTrackingMode(.followWithCourse, animated: glides, completionHandler: nil)
            case .whole:
                map.setUserTrackingMode(.none, animated: false, completionHandler: nil)
                let places = parent.whole.joined() + [me.place]
                guard let bounds = MLNCoordinateBounds(around: places) else { return }
                let upright = map.camera
                upright.heading = 0
                let camera = map.camera(
                    upright, fitting: bounds, edgePadding: UIEdgeInsets(top: 72, left: 34, bottom: 34, right: 34))
                map.setCamera(camera, animated: glides)
            }
        }

        func mapViewDidFinishLoadingMap(_ mapView: MLNMapView) { show(on: mapView) }

        /// More of the map ahead of the hiker than behind them.
        func mapViewUserLocationAnchorPoint(_ mapView: MLNMapView) -> CGPoint {
            CGPoint(x: mapView.bounds.midX, y: mapView.bounds.height * 0.68)
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            func source(_ id: String, _ shape: MLNShape?) -> MLNShapeSource {
                let source = MLNShapeSource(identifier: id, shape: shape, options: nil)
                style.addSource(source)
                return source
            }
            var lines =
                parent.isOver
                ? Hike.Drawn(other: parent.hike?.lines ?? []) : parent.plan?.drawn ?? parent.hike?.drawn ?? .init()
            // Only what is still to come is loud.
            if parent.ahead != nil {
                // A route is on trails that are there already.
                if parent.hike?.route == nil { lines.other += lines.walk }
                lines.walk = []
            }
            let walked = source("walked", nil)
            let back = source("back", nil)
            let ahead = source("ahead", nil)
            let me = source("me", nil)

            // Under the names, so they stay readable. On the trail no name may hide the way back or a closed part.
            let names = style.layers.first { $0 is MLNSymbolStyleLayer }
            for (layers, isOverNames) in [
                (MapLook.layers("other", source("other", MapLook.shape(lines.other)), .other, dark: isDark), false),
                (
                    MapLook.layers("unknown", source("unknown", MapLook.shape(lines.unknown)), .unknown, dark: isDark),
                    false
                ),
                (MapLook.layers("walk", source("walk", MapLook.shape(lines.walk)), .walk, dark: isDark), false),
                (MapLook.layers("walked", walked, .walked, dark: isDark), false),
                // Above it: there and back, the same ground is both.
                (MapLook.layers("ahead", ahead, .walk, dark: isDark), false),
                (MapLook.layers("back", back, .back, dark: isDark), parent.isOnTrail),
                (
                    MapLook.layers("closed", source("closed", MapLook.shape(lines.closed)), .closed, dark: isDark),
                    parent.isOnTrail
                ),
            ] {
                for layer in layers {
                    if let names, !isOverNames { style.insertLayer(layer, below: names) } else { style.addLayer(layer) }
                }
            }

            // It looks like the rest of the walk, so words say which it is.
            if !parent.isOver, let around = parent.hike?.lines(.reroute).max(by: { $0.count < $1.count }) {
                let middle = source("around", MapLook.points([around[around.count / 2]]))
                style.addLayer(MapLook.words("way-around", middle, "Way around", dark: isDark))
            }

            // A short closed stretch is too small to see on a long trail, so each has a sign where there is room.
            style.setImage(MapLook.closedSign(dark: isDark), forName: "closed-sign")
            let middles = lines.closed.map { $0[$0.count / 2] }
            style.addLayer(
                MapLook.symbols("closed-signs", source("middles", MapLook.points(middles)), image: "closed-sign"))
            style.setImage(MapLook.parkingSign, forName: "parking-sign")
            let parking = MapLook.points(parent.hike?.parking.map(\.coordinate) ?? [])
            style.addLayer(MapLook.symbols("parking-signs", source("parking", parking), image: "parking-sign"))
            // Where a route begins, and where it ends when that is somewhere else.
            if !parent.isOver, let route = parent.plan?.route ?? parent.hike?.route, let first = route.line.first {
                if route.shape == .oneWay, let last = route.line.last {
                    let end = source("end", MapLook.points([last]))
                    style.addLayer(MapLook.mark("end", end, radius: 7, dark: isDark))
                }
                let start = source("start", MapLook.points([first]))
                style.addLayer(MapLook.mark("start", start, radius: 9, dark: isDark))
                style.addLayer(MapLook.words("start-word", start, "Start", dark: isDark))
            }
            style.addLayer(MapLook.dot(me))

            (self.walked, self.back, self.me, self.ahead) = (walked, back, me, ahead)
            (drawnPoints, drawnBack, drawnAhead, drawnPlace) = (-1, nil, nil, nil)
            draw()
        }

        /// What changes while the map is open.
        func draw() {
            if let me, drawnPlace != .some(parent.place) {
                drawnPlace = .some(parent.place)
                me.shape = parent.place.map { MapLook.points([$0]) }
            }
            if let back, drawnBack != parent.back {
                drawnBack = parent.back
                back.shape = MapLook.shape([parent.back])
            }
            if let ahead, drawnAhead != parent.ahead {
                drawnAhead = parent.ahead
                ahead.shape = MapLook.shape(parent.ahead ?? [])
            }
            let points = parent.walked.reduce(0) { $0 + $1.count }
            guard let walked, points != drawnPoints else { return }
            drawnPoints = points
            walked.shape = MapLook.shape(parent.walked)
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            if !reason.isDisjoint(with: [.gesturePan, .gesturePinch, .gestureZoomIn, .gestureZoomOut]) {
                isMoved = true
            }
            // Only a hiker moving the map ends this. Told later, as this can arrive during a view update.
            guard reason.contains(.gesturePan), parent.shown.wrappedValue != .other else { return }
            showing = .other
            let shown = parent.shown
            Task { shown.wrappedValue = .other }
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            annotation is MLNUserLocation ? YouView(annotation: annotation, reuseIdentifier: "you") : nil
        }
    }
}

/// Tells the map where the hiker is, so that it never asks for the location itself and shows the same place as the rest
/// of the screen.
@MainActor
final class GivenLocation: NSObject, @preconcurrency MLNLocationManager {
    weak var delegate: MLNLocationManagerDelegate?
    var headingOrientation = CLDeviceOrientation.portrait
    var authorizationStatus: CLAuthorizationStatus { .authorizedWhenInUse }
    var me: HikeMapView.Me? { didSet { if me != oldValue { tell() } } }

    func tell() {
        guard let me else { return }
        let location = CLLocation(
            coordinate: me.place.location, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: -1,
            course: me.facing ?? -1, speed: 0, timestamp: .now)
        delegate?.locationManager(self, didUpdate: [location])
    }

    func startUpdatingLocation() { tell() }
    func stopUpdatingLocation() {}
    func requestAlwaysAuthorization() {}
    func requestWhenInUseAuthorization() {}
    func startUpdatingHeading() {}
    func stopUpdatingHeading() {}
    func dismissHeadingCalibrationDisplay() {}
}

/// You on the map: the logo's shape, upright and blue, the way you face. A dot when the phone doesn't know.
private final class YouView: MLNUserLocationAnnotationView {
    private let arrow = UIImageView(image: UIImage(named: "you"))
    private let dot = UIView(frame: CGRect(x: 0, y: 0, width: 25, height: 25))

    override init(annotation: MLNAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        frame = CGRect(x: 0, y: 0, width: 56, height: 56)
        isUserInteractionEnabled = false
        dot.backgroundColor = MapLook.blue
        dot.layer.cornerRadius = 12.5
        dot.layer.borderWidth = 3.5
        dot.layer.borderColor = UIColor.white.cgColor
        for view in [arrow, dot] {
            view.center = CGPoint(x: bounds.midX, y: bounds.midY)
            addSubview(view)
        }
    }

    override func update() {
        let facing = userLocation?.location?.course ?? -1
        (arrow.isHidden, dot.isHidden) = (facing < 0, facing >= 0)
        guard facing >= 0, let mapView else { return }
        arrow.transform = CGAffineTransform(rotationAngle: (facing - mapView.direction) * .pi / 180)
    }
}

extension MapStyle {
    static func url(of pack: OfflinePack, dark: Bool, detail: Detail = .full) -> URL? {
        do {
            return try url(pack: pack.folder, dark: dark, detail: detail)
        } catch {
            assertionFailure("No map style: \(error)")
            return nil
        }
    }
}

/// Tells when it has a new size. MapLibre knows it only once the view is laid out, which can be after the last update
/// by SwiftUI, and fitted before that a map shows far too much.
final class SizedMapView: MLNMapView {
    var onResize: ((SizedMapView) -> Void)?
    private(set) var laidOutSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        onResize?(self)
    }
}

extension MLNMapView {
    /// The same for every map in the app. Whose map it is stands on each screen (`MapCredit`).
    func setUp() {
        logoView.isHidden = true
        attributionButton.isHidden = true
        compassViewPosition = .topRight
        minimumZoomLevel = 6
        maximumZoomLevel = 18
        automaticallyAdjustsContentInset = false
    }
}
