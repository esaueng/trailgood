import MapLibre
import SwiftUI
import TrailKit

/// The offline map with one hike's trails and parking, and where the hiker walked.
struct HikeMapView: UIViewRepresentable {
    enum Tracking {
        case none, follow, heading
    }

    /// Nil when a newer pack no longer has the hike.
    let hike: Hike?
    let pack: OfflinePack
    var walked: [[Coordinate]] = []
    /// After the hike only where the hiker walked is loud.
    var isOver = false
    /// Where the hiker is before the hike, from one look.
    var place: Coordinate?
    /// Keeps showing where the hiker is.
    var showsUser = false
    var tracking: Binding<Tracking> = .constant(.none)
    /// Space covered by panels, kept clear when the map is fitted or centered.
    var insets = UIEdgeInsets(top: 32, left: 32, bottom: 32, right: 32)

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SizedMapView {
        let coordinator = context.coordinator
        // Given a style from the start: without one MapLibre asks the web for its demo style.
        let map = SizedMapView(frame: .zero, styleURL: coordinator.styleURL(dark: colorScheme == .dark))
        map.delegate = coordinator
        map.setUp()
        map.onResize = { [weak coordinator] in
            coordinator?.fit($0)
            coordinator?.track(on: $0)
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
        if map.showsUserLocation != showsUser { map.showsUserLocation = showsUser }
        coordinator.track(on: map)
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
        private var me: MLNShapeSource?
        private var drawnPoints = -1

        init(_ parent: HikeMapView) { self.parent = parent }

        func useStyle(on map: MLNMapView, dark: Bool) {
            guard isDark != dark else { return }
            (walked, me) = (nil, nil)
            map.styleURL = styleURL(dark: dark)
        }

        func styleURL(dark: Bool) -> URL? {
            isDark = dark
            return MapStyle.url(of: parent.pack, dark: dark)
        }

        /// Shows the whole trail, or the whole hike when it is over, until the map is moved.
        func fit(_ map: SizedMapView) {
            let size = map.laidOutSize
            guard size.width > 0, fitted != size, !hasFitted || !isMoved && !parent.showsUser else { return }
            let lines = parent.isOver && !parent.walked.isEmpty ? parent.walked : parent.hike?.lines ?? []
            guard let bounds = MLNCoordinateBounds(around: lines.joined()) else { return }
            fitted = size
            map.setVisibleCoordinateBounds(bounds, edgePadding: .zero, animated: false, completionHandler: nil)
            if map.zoomLevel > 16 { map.setZoomLevel(16, animated: false) }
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
            map.setUserTrackingMode(mode, animated: !parent.reduceMotion, completionHandler: nil)
        }

        func mapViewDidFinishLoadingMap(_ mapView: MLNMapView) { track(on: mapView) }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            func source(_ id: String, _ shape: MLNShape?) -> MLNShapeSource {
                let source = MLNShapeSource(identifier: id, shape: shape, options: nil)
                style.addSource(source)
                return source
            }
            let lines = parent.isOver ? Hike.Drawn(other: parent.hike?.lines ?? []) : parent.hike?.drawn ?? .init()
            let walked = source("walked", nil)
            let me = source("me", nil)

            // Under the names, so they stay readable.
            let names = style.layers.first { $0 is MLNSymbolStyleLayer }
            for layer in [
                MapLook.layers("other", source("other", MapLook.shape(lines.other)), .other, dark: isDark),
                MapLook.layers("walk", source("walk", MapLook.shape(lines.walk)), .walk, dark: isDark),
                MapLook.layers("walked", walked, .walked, dark: isDark),
                MapLook.layers("closed", source("closed", MapLook.shape(lines.closed)), .closed, dark: isDark),
            ].joined() {
                if let names { style.insertLayer(layer, below: names) } else { style.addLayer(layer) }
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
            style.addLayer(MapLook.dot(me))

            (self.walked, self.me) = (walked, me)
            drawnPoints = -1
            draw()
        }

        /// What changes while the map is open.
        func draw() {
            me?.shape = parent.place.map { MapLook.points([$0]) }
            let points = parent.walked.reduce(0) { $0 + $1.count }
            guard let walked, points != drawnPoints else { return }
            drawnPoints = points
            walked.shape = MapLook.shape(parent.walked)
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            if !reason.isDisjoint(with: [.gesturePan, .gesturePinch, .gestureZoomIn, .gestureZoomOut]) {
                isMoved = true
            }
            // Only a hiker moving the map stops tracking. Told later, as this can arrive during a view update.
            guard reason.contains(.gesturePan), parent.tracking.wrappedValue != .none else { return }
            let tracking = parent.tracking
            Task { tracking.wrappedValue = .none }
        }

        func mapView(
            styleForDefaultUserLocationAnnotationView mapView: MLNMapView
        ) -> MLNUserLocationAnnotationViewStyle {
            let style = MLNUserLocationAnnotationViewStyle()
            style.puckFillColor = MapLook.blue
            style.puckArrowFillColor = MapLook.blue
            return style
        }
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
