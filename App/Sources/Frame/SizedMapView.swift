import MapLibre
import UIKit

/// Tells when it has a new size. MapLibre knows it only once the view is laid out, which can be after the last update
/// by SwiftUI, and fitted before that a map shows far too much. And it doesn't turn by accident (`Twist`).
final class SizedMapView: MLNMapView {
    var onResize: ((SizedMapView) -> Void)?
    private(set) var laidOutSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        onResize?(self)
    }

    private var twist = Twist()

    /// In front of MapLibre's own, which adds up every tremble of the fingers and turns from 3° on, or at once when they
    /// turned before they moved apart. It is told of nothing until then.
    @objc(handleRotateGesture:) private func turn(with fingers: UIRotationGestureRecognizer) {
        if fingers.state == .began { twist = Twist() }
        if !twist.isMeant {
            twist.add(fingers.rotation * 180 / .pi)
            // Else the map would catch up with them in one go.
            fingers.rotation = 0
        }
        guard twist.isMeant else { return }
        // Without going on by itself at the end. MapLibre would ask whether it may, and after a no it waits for the end of
        // this gesture for good, and never says again that the map has come to rest.
        let rate = decelerationRate
        if fingers.state != .began, fingers.state != .changed {
            decelerationRate = MLNMapViewDecelerationRate.immediate.rawValue
        }
        letMapLibre(#selector(turn(with:)), fingers)
        decelerationRate = rate
    }

    /// How far two fingers have gone together since the last time, points, while MapLibre asks whether it may zoom with them. It
    /// moves the map along with them after a yes, and says nothing of it. Nil while it asks for anything else.
    private(set) var slide: CGPoint?
    private var between: (place: CGPoint, fingers: Int)?

    @objc(handlePinchGesture:) private func pinch(with fingers: UIPinchGestureRecognizer) {
        let (place, count) = (fingers.location(in: self), fingers.numberOfTouches)
        slide = .zero
        // With another finger, or one less, the place between them is another one. And a map that is with the hiker stays there.
        if fingers.state == .changed, userTrackingMode == .none, let between, between.fingers == count {
            slide = CGPoint(x: place.x - between.place.x, y: place.y - between.place.y)
        }
        letMapLibre(#selector(pinch(with:)), fingers)
        (slide, between) = (nil, (place, count))
    }

    /// What it does itself with fingers.
    private func letMapLibre(_ name: Selector, _ fingers: UIGestureRecognizer) {
        guard let own = class_getInstanceMethod(MLNMapView.self, name) else { return }
        typealias Own = @convention(c) (MLNMapView, Selector, UIGestureRecognizer) -> Void
        unsafeBitCast(method_getImplementation(own), to: Own.self)(self, name, fingers)
    }
}

extension MLNMapView {
    /// A finger moves the map.
    var isTouched: Bool {
        (gestureRecognizers ?? []).contains { fingers in
            !(fingers is UITapGestureRecognizer) && (fingers.state == .began || fingers.state == .changed)
        }
    }

    /// What stays in its place while fingers zoom or turn the map, points from its middle: the hiker, or the place between them.
    /// One finger alone does it around the middle.
    var pivot: CGPoint {
        var place = CGPoint(x: bounds.midX, y: bounds.midY)
        if userTrackingMode != .none, let me = userLocation {
            place = convert(me.coordinate, toPointTo: self)
        } else if let fingers = gestureRecognizers?.first(where: { fingers in
            (fingers is UIPinchGestureRecognizer || fingers is UIRotationGestureRecognizer
                || fingers is UITapGestureRecognizer)
                && [.began, .changed, .ended].contains(fingers.state)
        }) {
            place = fingers.location(in: self)
        }
        return CGPoint(x: place.x - bounds.midX, y: place.y - bounds.midY)
    }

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
