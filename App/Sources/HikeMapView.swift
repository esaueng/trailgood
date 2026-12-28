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

    /// In outline until all of it is read. Nil when the data no longer has the hike.
    let hike: Hike?
    let ground: Ground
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
        private var ground: Ground?
        /// The size of the map when it was last fitted.
        private var fitted = CGSize.zero
        private var isMoved = false
        private var hasFitted: Bool { fitted != .zero }
        private let walk: WalkPart
        /// Nil until the style is there.
        private var me: MLNShapeSource?
        /// Nil until it is drawn, also when that is nowhere.
        private var drawnPlace: Coordinate??
        let location = GivenLocation()
        private var showing: Shown?

        init(_ parent: HikeMapView) { (self.parent, walk) = (parent, WalkPart(isOnTrail: parent.isOnTrail)) }

        /// Also when the map of the region has come, or is deleted, while the screen is open.
        func useStyle(on map: MLNMapView, dark: Bool) {
            guard isDark != dark || ground != parent.ground else { return }
            me = nil
            map.styleURL = styleURL(dark: dark)
        }

        func styleURL(dark: Bool) -> URL? {
            (isDark, ground) = (dark, parent.ground)
            return MapStyle.url(of: parent.ground, dark: dark, detail: parent.isOnTrail ? .trail : .full)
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
                map.setUserTrackingMode(
                    MapModel.turnsWithMe.value ? .followWithCourse : .follow, animated: glides, completionHandler: nil)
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
            let layers = MapLayers(style, isDark: isDark)
            walk.add(to: layers)
            let me = layers.source("me")
            layers.add(MapLook.dot(me))
            (self.me, drawnPlace) = (me, nil)
            draw()
        }

        /// What changes while the map is open.
        func draw() {
            guard let me else { return }
            walk.draw(
                MapScene.Walk(
                    hike: parent.hike, plan: parent.plan, walked: parent.walked, isOver: parent.isOver,
                    back: parent.back, ahead: parent.ahead))
            guard drawnPlace != .some(parent.place) else { return }
            drawnPlace = .some(parent.place)
            me.shape = MapLook.points([parent.place].compactMap(\.self))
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

/// Tells when it has a new size. MapLibre knows it only once the view is laid out, which can be after the last update
/// by SwiftUI, and fitted before that a map shows far too much.
final class SizedMapView: MLNMapView {
    var onResize: ((SizedMapView) -> Void)?
    private(set) var laidOutSize = CGSize.zero
    /// The screen around it tells what is on it, and has a compass and a credit of its own.
    var isSilent = false

    override func accessibilityElementCount() -> Int { isSilent ? 0 : super.accessibilityElementCount() }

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
