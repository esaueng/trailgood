import MapLibre
import UIKit

/// Tells the map where the hiker is, so that it never asks for the location itself and shows the same place as the rest
/// of the screen.
@MainActor
final class GivenLocation: NSObject, @preconcurrency MLNLocationManager {
    weak var delegate: MLNLocationManagerDelegate?
    var headingOrientation = CLDeviceOrientation.portrait
    var authorizationStatus: CLAuthorizationStatus { .authorizedWhenInUse }
    var me: MapScene.You? { didSet { if me != oldValue { tell() } } }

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
final class YouView: MLNUserLocationAnnotationView {
    private let arrow = UIImageView(image: UIImage(named: "you"))
    private let dot = UIView(frame: CGRect(x: 0, y: 0, width: 25, height: 25))
    /// A tap on it is one on the map, and MapLibre would keep it for itself: it looks for it in here.
    private let nothing = CALayer()
    override var hitTestLayer: CALayer? { nothing }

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
